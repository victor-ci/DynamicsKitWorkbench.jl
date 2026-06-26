"""
Interactive browser workbench for manual bifurcation refinement.

This MVP serves a local single-page app backed by the existing brute-force,
continuation, and branch-refinement routines. It is intentionally API-shaped so
it can evolve into a richer frontend later without rewriting the Julia side.
"""

mutable struct WorkbenchBranchEntry
    id::String
    branch::BranchResult
    source::String
    notes::Vector{String}
    metadata::Dict{String, Any}
end

mutable struct WorkbenchSnapshot
    id::String
    label::String
    branches::Vector{WorkbenchBranchEntry}
    created_at::DateTime
    refinement_summary::Vector{Dict{String, Any}}
end

mutable struct WorkbenchSession
    id::String
    analysis_type::String
    system_key::String
    system_label::String
    system::DynamicalSystem
    system_options::Dict{String, Any}
    import_source::Dict{String, Any}
    base_params::Vector{Float64}
    run_config::Dict{String, Any}
    data::Dict{String, Any}
    history::Vector{WorkbenchSnapshot}
    current_snapshot::Union{Nothing, WorkbenchSnapshot}
    preview_snapshot::Union{Nothing, WorkbenchSnapshot}
    saved_file::Union{Nothing, String}
    analysis_runtime_ms::Float64
    preview_runtime_ms::Float64
    log_file::Union{Nothing, String}
    result_file::Union{Nothing, String}
    cache_key::Union{Nothing, String}
    cache_hit::Bool
    ui_state::Dict{String, Any}
end

const _WORKBENCH_ASSET_DIR = joinpath(@__DIR__, "assets")
const _WORKBENCH_SESSIONS = Dict{String, WorkbenchSession}()
const _WORKBENCH_IMPORTED_SPECS = Dict{String, Dict{String, Any}}()
const _WORKBENCH_LOCK = ReentrantLock()
const _WORKBENCH_LOG_LOCKS = Dict{String, ReentrantLock}()
const _WORKBENCH_LOG_LOCKS_GUARD = ReentrantLock()
const _WORKBENCH_LOG_HANDLES = Dict{String, IOStream}()
const _WORKBENCH_LOG_HANDLES_GUARD = ReentrantLock()
const _WORKBENCH_IMPORTED_MODULES = Dict{String, NamedTuple{(:import_mod, :constructor_cache), Tuple{Module, Dict{String, Any}}}}()
const _WORKBENCH_IMPORTED_MODULES_GUARD = ReentrantLock()
const _WORKBENCH_DEFAULT_VAR_DIR = normpath(joinpath(@__DIR__, "..", "var"))
const _WORKBENCH_RESULT_SCHEMA_VERSION = 3
const _WORKBENCH_GRID_CACHE_SCHEMA = "workbench-grid-cache-v1"
const _WORKBENCH_GRID_CACHE_ALGORITHM_VERSION = 1
const _WORKBENCH_IMPLEMENTATION_FINGERPRINT_VERSION = 1
const _WORKBENCH_TRACE_CACHE = Dict{String, Dict{Tuple{String, UInt64}, Vector}}()
const _WORKBENCH_TRACE_CACHE_LOCK = ReentrantLock()
const _WORKBENCH_RUNTIME_FINGERPRINT_REF = Ref{Union{Nothing, Dict{String, String}}}(nothing)
const _WORKBENCH_RUNTIME_FINGERPRINT_LOCK = ReentrantLock()
const _WORKBENCH_IMPLEMENTATION_FINGERPRINT_REF = Ref{Union{Nothing, Dict{String, Any}}}(nothing)
const _WORKBENCH_IMPLEMENTATION_FINGERPRINT_LOCK = ReentrantLock()

# Singleton "currently running" log pointer used by GET /api/runs/active-progress.
# The backend enforces one active analysis at a time so this remains accurate
# even if overlapping clients submit POST /api/runs concurrently.
const _WORKBENCH_ACTIVE_LOG_REF = Ref{String}("")
const _WORKBENCH_ACTIVE_LOG_LOCK = ReentrantLock()

struct WorkbenchBusyError <: Exception
    message::String
end

Base.showerror(io::IO, err::WorkbenchBusyError) = print(io, err.message)

function _begin_workbench_active_log(path::AbstractString)
    lock(_WORKBENCH_ACTIVE_LOG_LOCK) do
        isempty(_WORKBENCH_ACTIVE_LOG_REF[]) || return false
        _WORKBENCH_ACTIVE_LOG_REF[] = String(path)
        # Clear any stale abort request from a prior run so this run starts clean.
        Threads.atomic_xchg!(_WORKBENCH_CANCEL, false)
        return true
    end
end

function _clear_workbench_active_log(path::AbstractString="")
    lock(_WORKBENCH_ACTIVE_LOG_LOCK) do
        if isempty(path) || _WORKBENCH_ACTIVE_LOG_REF[] == path
            _WORKBENCH_ACTIVE_LOG_REF[] = ""
        end
    end
    return nothing
end

function _get_workbench_active_log()
    lock(_WORKBENCH_ACTIVE_LOG_LOCK) do
        _WORKBENCH_ACTIVE_LOG_REF[]
    end
end

# Cooperative cancellation for the single active run. The abort endpoint sets the
# atomic flag; the run checks it at phase boundaries and inside its hot loops and
# throws `WorkbenchAbortedError`, which the run handler turns into a clean
# "aborted" response (no partial session is stored).
const _WORKBENCH_CANCEL = Threads.Atomic{Bool}(false)

struct WorkbenchAbortedError <: Exception end
Base.showerror(io::IO, ::WorkbenchAbortedError) = print(io, "Analysis aborted by user.")

_reset_workbench_abort() = (Threads.atomic_xchg!(_WORKBENCH_CANCEL, false); nothing)
_workbench_abort_requested() = _WORKBENCH_CANCEL[]
_check_workbench_abort() = _workbench_abort_requested() && throw(WorkbenchAbortedError())

# Request abort of the in-flight run. Returns true only if a run was actually
# active (so the UI can distinguish "stopped a run" from "nothing to stop").
function _request_workbench_abort()
    lock(_WORKBENCH_ACTIVE_LOG_LOCK) do
        isempty(_WORKBENCH_ACTIVE_LOG_REF[]) && return false
        Threads.atomic_xchg!(_WORKBENCH_CANCEL, true)
        return true
    end
end

function _read_log_tail(file_path::AbstractString; max_lines::Int=12, chunk_bytes::Int=4096)
    (isempty(file_path) || max_lines <= 0 || chunk_bytes <= 0) && return String[]
    isfile(file_path) || return String[]
    lock(_workbench_log_file_lock(file_path)) do
        try
            open(file_path, "r") do io
                file_size = stat(file_path).size
                file_size <= 0 && return String[]

                pos = file_size
                newline_count = 0
                chunks = Vector{Vector{UInt8}}()

                while pos > 0 && newline_count <= max_lines
                    start_pos = max(0, pos - chunk_bytes)
                    read_len = pos - start_pos
                    seek(io, start_pos)
                    chunk = read(io, read_len)
                    pushfirst!(chunks, chunk)
                    newline_count += count(==(UInt8('\n')), chunk)
                    pos = start_pos
                end

                data = UInt8[]
                sizehint!(data, sum(length, chunks))
                for chunk in chunks
                    append!(data, chunk)
                end
                isempty(data) && return String[]

                lines = collect(eachline(IOBuffer(data)))
                if pos > 0 && !isempty(lines)
                    popfirst!(lines)
                end
                len = length(lines)
                len == 0 && return String[]
                first_idx = max(1, len - max_lines + 1)
                return lines[first_idx:len]
            end
        catch
            return String[]
        end
    end
end

# Match "[PHASE] <label>" log lines emitted by _run_workbench_analysis. Returns
# the phase label of the most recent tag in the supplied tail, or "" if absent.
function _extract_latest_phase(tail::Vector{String})
    phase = ""
    for line in tail
        idx = findfirst("[PHASE] ", line)
        if !isnothing(idx)
            phase = strip(line[(last(idx) + 1):end])
        end
    end
    return String(phase)
end

function _workbench_active_progress()
    log_path = _get_workbench_active_log()
    if isempty(log_path)
        return Dict{String, Any}("active" => false, "phase" => "", "tail" => String[])
    end
    tail = _read_log_tail(log_path)
    phase = _extract_latest_phase(tail)
    return Dict{String, Any}(
        "active" => true,
        "phase" => phase,
        "tail" => tail,
    )
end

_workbench_var_dir() = normpath(_as_string(get(ENV, "BIFURCATIONEXPLORER_WORKBENCH_VAR_DIR", _WORKBENCH_DEFAULT_VAR_DIR), _WORKBENCH_DEFAULT_VAR_DIR))
_workbench_log_dir() = normpath(_as_string(get(ENV, "BIFURCATIONEXPLORER_WORKBENCH_LOG_DIR", joinpath(_workbench_var_dir(), "output", "workbench_logs")), joinpath(_workbench_var_dir(), "output", "workbench_logs")))
_workbench_result_dir() = normpath(_as_string(get(ENV, "BIFURCATIONEXPLORER_WORKBENCH_RESULT_DIR", joinpath(_workbench_var_dir(), "output", "workbench_results")), joinpath(_workbench_var_dir(), "output", "workbench_results")))
_workbench_skeleton_cache_dir() = normpath(_as_string(get(ENV, "BIFURCATIONEXPLORER_WORKBENCH_SKELETON_CACHE_DIR", joinpath(_workbench_var_dir(), "cache")), joinpath(_workbench_var_dir(), "cache")))
_workbench_grid_cache_dir() = normpath(_as_string(get(ENV, "BIFURCATIONEXPLORER_WORKBENCH_GRID_CACHE_DIR", joinpath(_workbench_var_dir(), "cache", "grid_results")), joinpath(_workbench_var_dir(), "cache", "grid_results")))

"""Supported analysis presets shown in the UI. Atlas is first so the UI
defaults to it on initial load."""
function _workbench_analysis_specs()
    [
        Dict(
            "id" => "atlas",
            "label" => "Automatic continuation atlas",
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
            "label" => "Continuation branches",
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
            "label" => "Brute-force diagram",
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
            "id" => "lyapunov_field",
            "label" => "Lyapunov field",
            "description" => "Sweeps two parameters directly and estimates the largest Lyapunov exponent at each grid cell without first running period classification.",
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
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "bifurcation_map",
            "label" => "2D bifurcation map",
            "description" => "Sweeps two parameters simultaneously and records the detected periodicity across the parameter plane.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => true,
                "viewToggles" => String[]
            )
        )
    ]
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
        "threaded" => "When enabled, the workbench asks the Julia backend to use threaded implementations where available. This only speeds things up when the server was launched with more than one Julia thread.",
        "reuseNeighborSeeds" => "For continuous systems, reuse converged seeds from nearby parameter values to accelerate further branch discovery.",
        "trimToMinimalPeriod" => "Trim each period-N continuation branch to the points whose minimal period is exactly N, dropping lower-period alias segments.",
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
        "mapAdaptiveRefinement" => "When enabled for fixed-seed 2D maps, detect cells whose corner period, status, or confidence differs and compute extra sparse samples near those boundaries.",
        "mapAdaptiveBudget" => "Maximum number of extra adaptive 2D map samples. Set 0 to use a conservative automatic budget based on the coarse grid size.",
        "mapAdaptiveMaxDepth" => "Maximum recursive subdivision depth for adaptive 2D map boundary refinement.",
        "mapAdaptiveMinConfidence" => "Optional confidence floor for adaptive 2D map refinement. Cells with any corner below this closure confidence are refined; 0 disables this trigger.",
        "mapAdaptiveConfidenceDelta" => "Optional confidence-range trigger for adaptive 2D map refinement. Cells whose corner confidence range exceeds this value are refined; 0 disables this trigger.",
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
        "lyapunovPerturbation" => "Initial separation between the two trajectories used to estimate the largest Lyapunov exponent.",
        "lyapunovNeutralTolerance" => "Exponents within this absolute band of zero are treated as neutral/periodic rather than chaotic.",
        "lyapunovDivergenceCutoff" => "Optional state-amplitude limit that aborts a sample if the orbit blows up; leave blank to disable.",
        # Power spectrum
        "spectrumMaxIters" => "Maximum ODE solver steps allowed for the uniformly sampled power-spectrum integration.",
        # Codim-2 (advanced)
        "codim2TrackingTolerance" => "Largest jump in the primary parameter allowed when stitching neighbouring slice candidates into one curve; blank picks a value from the sweep range.",
        "codim2AnchorSecond" => "Secondary-parameter value used to seed curve stitching; blank starts from the middle of the secondary range.",
        "codim2AnchorCandidateIndex" => "Which detected bifurcation point to start from on the anchor slice when several are present (1 = first).",
        "codim2DiagnosticsMaxPoints" => "Maximum branch points sampled per slice when the period-doubling fallback inspects Floquet stability.",
        "codim2FallbackToStabilityFlips" => "If no explicit period-doubling point is detected on a slice, fall back to locating where branch stability flips.",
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
        "initialPoint" => "Comma-separated full initial state overriding the system default for brute-force, continuation, and atlas runs. Blank uses the system default.",
        "phaseMaxIters" => "Maximum ODE solver steps for the phase-portrait integration; blank uses the solver default.",
        # Caching
        "fileCache" => "Reuse a cached result when the configuration is identical instead of recomputing; disable to force a fresh run.",
        "cacheSalt" => "Optional text mixed into the result-cache key to force a distinct cache entry without changing any other setting.",
        # Basins (advanced)
        "basinsXIndex" => "State coordinate varied along the basins grid's horizontal axis.",
        "basinsYIndex" => "State coordinate varied along the basins grid's vertical axis.",
        "basinsIcTemplate" => "Comma-separated full initial state; the two grid axes overwrite their coordinates and the rest stay fixed. Blank uses the system default.",
        # 2D map (advanced)
        "mapPrecision" => "Orbit-matching tolerance used when detecting each cell's period in the 2D map.",
        "mapIterations" => "Post-transient iterations or section crossings recorded per 2D-map grid cell.",
        "mapInitialPoint" => "Comma-separated full initial state overriding the system default for fixed-seed 2D maps. Blank uses the system default.",
        "mapMultiSeedInitialPoints" => "Extra initial conditions tried per cell in addition to the base map seed to expose coexisting attractors; one state vector per line.",
        "mapLyapunovEnabled" => "Also estimate the largest Lyapunov exponent at every cell during a 2D bifurcation map, enabling the period-map ↔ Lyapunov-field view toggle after the run.",
        "mapLyapunovIterations" => "Renormalized iterations averaged for each cell's Lyapunov estimate. The dedicated Lyapunov-field analysis uses the same setting directly, without first running period classification.",
        "mapLyapunovTransient" => "Initial iterations discarded before each cell's Lyapunov average. The dedicated Lyapunov-field analysis uses the same transient directly from the fixed initial condition.",
        "mapLyapunovPerturbation" => "Initial trajectory separation used for the per-cell Lyapunov estimate.",
        "mapLyapunovNeutralTolerance" => "Exponents within this band of zero are shown as neutral rather than chaotic in the Lyapunov field.",
        "mapReuseNeighborSeeds" => "Legacy compatibility flag for the older neighbour-seed map payload; superseded by the seed-mode selector.",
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
        Dict("key" => "bifurcationParam", "label" => "Bifurcation parameter", "type" => "select", "group" => "analysis", "fieldId" => "bifurcationParamField", "inputId" => "bifurcationParam", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "power_spectrum", "skeleton", "basins"], "default" => ""),
        Dict("key" => "linkedBifurcationParams", "label" => "Linked bifurcation parameters", "type" => "multi_select", "group" => "analysis", "fieldId" => "linkedBifurcationParamsField", "inputId" => "linkedBifurcationParams", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "power_spectrum", "skeleton"], "default" => String[]),
        Dict("key" => "paramMin", "label" => "Parameter minimum", "type" => "number", "group" => "analysis", "fieldId" => "paramMinField", "inputId" => "paramMin", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "skeleton"], "default" => 0.0),
        Dict("key" => "paramMax", "label" => "Parameter maximum", "type" => "number", "group" => "analysis", "fieldId" => "paramMaxField", "inputId" => "paramMax", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "skeleton"], "default" => 1.0),
        Dict("key" => "periods", "label" => "Periods", "type" => "csv_int", "group" => "analysis", "fieldId" => "periodsField", "inputId" => "periodsInput", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => [1, 2]),
        Dict("key" => "skeletonParams", "label" => "Skeleton parameters", "type" => "csv_number", "group" => "analysis", "fieldId" => "skeletonParamsField", "inputId" => "skeletonParamsInput", "appliesTo" => ["continuation"], "default" => [0.5]),
        Dict("key" => "highPeriodSplitAt", "label" => "High-period split", "type" => "optional_nonnegative_int", "group" => "analysis", "fieldId" => "highPeriodSplitAtField", "inputId" => "highPeriodSplitAt", "appliesTo" => ["continuation"], "default" => 0),
        Dict("key" => "highPeriodSkeletons", "label" => "High-period skeleton parameters", "type" => "csv_number", "group" => "analysis", "fieldId" => "highPeriodSkeletonsField", "inputId" => "highPeriodSkeletons", "appliesTo" => ["continuation"], "default" => Float64[]),
        Dict("key" => "skeletonParam", "label" => "Skeleton parameter", "type" => "optional_number", "group" => "analysis", "fieldId" => "skeletonParamField", "inputId" => "skeletonParamInput", "appliesTo" => ["skeleton"], "default" => nothing),
        Dict("key" => "bfSteps", "label" => "Brute-force steps", "type" => "int", "group" => "brute_force", "fieldId" => "bfStepsField", "inputId" => "bfSteps", "appliesTo" => ["atlas", "brute_force"], "default" => 120),
        Dict("key" => "bfIterations", "label" => "Brute-force iterations", "type" => "int", "group" => "brute_force", "fieldId" => "bfIterationsField", "inputId" => "bfIterations", "appliesTo" => ["atlas", "brute_force"], "default" => 240),
        Dict("key" => "bfTransient", "label" => "Brute-force transient", "type" => "int", "group" => "brute_force", "fieldId" => "bfTransientField", "inputId" => "bfTransient", "appliesTo" => ["atlas", "brute_force"], "default" => 180),
        Dict("key" => "bruteForceGridCache", "label" => "Brute-force cache", "type" => "bool", "group" => "brute_force", "fieldId" => "bruteForceGridCacheField", "inputId" => "bruteForceGridCache", "appliesTo" => ["brute_force"], "default" => true),
        Dict("key" => "lyapunovSteps", "label" => "Lyapunov steps", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovStepsField", "inputId" => "lyapunovSteps", "appliesTo" => ["lyapunov_diagram"], "default" => 160),
        Dict("key" => "lyapunovIterations", "label" => "Lyapunov iterations", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovIterationsField", "inputId" => "lyapunovIterations", "appliesTo" => ["lyapunov_diagram"], "default" => 240),
        Dict("key" => "lyapunovTransient", "label" => "Lyapunov transient", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovTransientField", "inputId" => "lyapunovTransient", "appliesTo" => ["lyapunov_diagram"], "default" => 180),
        Dict("key" => "codim2Periods", "label" => "Codim-2 periods", "type" => "csv_int", "group" => "codim2", "fieldId" => "codim2PeriodsField", "inputId" => "codim2PeriodsInput", "appliesTo" => ["codim2_curves"], "default" => [1]),
        Dict("key" => "codim2Kind", "label" => "Codim-2 bifurcation kind", "type" => "select", "group" => "codim2", "fieldId" => "codim2KindField", "inputId" => "codim2Kind", "appliesTo" => ["codim2_curves"], "default" => "pd", "options" => [Dict("value" => "pd", "label" => "Period-doubling"), Dict("value" => "fold", "label" => "Fold"), Dict("value" => "ns", "label" => "Neimark-Sacker / Hopf")]),
        Dict("key" => "codim2EndpointMargin", "label" => "Codim-2 endpoint margin", "type" => "number", "group" => "codim2", "fieldId" => "codim2EndpointMarginField", "inputId" => "codim2EndpointMargin", "appliesTo" => ["codim2_curves"], "default" => 0.0),
        Dict("key" => "codim2TrackingMode", "label" => "Codim-2 tracking mode", "type" => "select", "group" => "codim2", "fieldId" => "codim2TrackingModeField", "inputId" => "codim2TrackingMode", "appliesTo" => ["codim2_curves"], "default" => "nearest", "options" => [Dict("value" => "nearest", "label" => "Track nearest family"), Dict("value" => "minimum", "label" => "Minimum candidate per slice"), Dict("value" => "maximum", "label" => "Maximum candidate per slice")], "advanced" => true),
        Dict("key" => "spectrumParamValues", "label" => "Spectrum parameter values", "type" => "csv_number", "group" => "spectrum", "fieldId" => "spectrumParamValuesField", "inputId" => "spectrumParamValues", "appliesTo" => ["power_spectrum"], "default" => Float64[]),
        Dict("key" => "spectrumTimeStart", "label" => "Spectrum time start", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTimeStartField", "inputId" => "spectrumTimeStart", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 0.0),
        Dict("key" => "spectrumTimeStop", "label" => "Spectrum time stop", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTimeStopField", "inputId" => "spectrumTimeStop", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 20.0),
        Dict("key" => "spectrumDt", "label" => "Spectrum sample dt", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumDtField", "inputId" => "spectrumDt", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 0.01),
        Dict("key" => "spectrumTailFraction", "label" => "Spectrum tail fraction", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTailFractionField", "inputId" => "spectrumTailFraction", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 0.6),
        Dict("key" => "spectrumStateIndex", "label" => "Spectrum state index", "type" => "int", "group" => "spectrum", "fieldId" => "spectrumStateIndexField", "inputId" => "spectrumStateIndex", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 1),
        Dict("key" => "spectrumWindow", "label" => "Spectrum window", "type" => "select", "group" => "spectrum", "fieldId" => "spectrumWindowField", "inputId" => "spectrumWindow", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => "hann", "options" => [Dict("value" => "hann", "label" => "Hann"), Dict("value" => "none", "label" => "None")]),
        Dict("key" => "solver", "label" => "Solver", "type" => "select", "group" => "solver", "fieldId" => "solverField", "inputId" => "solverSelect", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "power_spectrum", "skeleton"], "systemKinds" => ["continuous"], "default" => "auto"),
        Dict("key" => "nInitial", "label" => "Initial seeds", "type" => "int", "group" => "solver", "fieldId" => "nInitialField", "inputId" => "nInitial", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 8),
        Dict("key" => "maxBranchesPerPeriod", "label" => "Max branches per period", "type" => "int", "group" => "continuation", "fieldId" => "maxBranchesPerPeriodField", "inputId" => "maxBranchesPerPeriod", "appliesTo" => ["continuation"], "default" => 3),
        Dict("key" => "ds", "label" => "Initial step size", "type" => "number", "group" => "continuation", "fieldId" => "dsField", "inputId" => "ds", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 0.01),
        Dict("key" => "dsmax", "label" => "Max step size", "type" => "number", "group" => "continuation", "fieldId" => "dsmaxField", "inputId" => "dsmax", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 0.05),
        Dict("key" => "dsmin", "label" => "Min step size", "type" => "number", "group" => "continuation", "fieldId" => "dsminField", "inputId" => "dsmin", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 1e-6),
        Dict("key" => "maxSteps", "label" => "Max continuation steps", "type" => "int", "group" => "continuation", "fieldId" => "maxStepsField", "inputId" => "maxSteps", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 600),
        Dict("key" => "palcAggressiveness", "label" => "PALC aggressiveness", "type" => "number", "group" => "continuation", "fieldId" => "palcAggressivenessField", "inputId" => "palcAggressiveness", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 0.5),
        Dict("key" => "reseedEnabled", "label" => "Enable reseeding", "type" => "bool", "group" => "continuation", "fieldId" => "reseedEnabledField", "inputId" => "reseedEnabled", "appliesTo" => ["atlas", "continuation"], "default" => true),
        Dict("key" => "reseedMaxAttempts", "label" => "Reseed attempts", "type" => "int", "group" => "continuation", "fieldId" => "reseedMaxAttemptsField", "inputId" => "reseedMaxAttempts", "appliesTo" => ["atlas", "continuation"], "default" => 3),
        Dict("key" => "reseedSkeletonInitial", "label" => "Reseed skeleton initials", "type" => "int", "group" => "continuation", "fieldId" => "reseedSkeletonInitialField", "inputId" => "reseedSkeletonInitial", "appliesTo" => ["atlas", "continuation"], "default" => 10),
        Dict("key" => "newtonTol", "label" => "Continuation Newton tolerance", "type" => "number", "group" => "continuation", "fieldId" => "newtonTolField", "inputId" => "newtonTol", "appliesTo" => ["atlas", "continuation"], "default" => 1e-8),
        Dict("key" => "newtonMaxIter", "label" => "Continuation Newton max iterations", "type" => "int", "group" => "continuation", "fieldId" => "newtonMaxIterField", "inputId" => "newtonMaxIter", "appliesTo" => ["atlas", "continuation"], "default" => 30),
        Dict("key" => "tol", "label" => "Skeleton Newton tolerance", "type" => "number", "group" => "solver", "fieldId" => "tolField", "inputId" => "tol", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 1e-8),
        Dict("key" => "maxIter", "label" => "Skeleton Newton max iterations", "type" => "int", "group" => "solver", "fieldId" => "maxIterField", "inputId" => "maxIter", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 40),
        Dict("key" => "fdStep", "label" => "Finite-difference step", "type" => "number", "group" => "solver", "fieldId" => "fdStepField", "inputId" => "fdStep", "appliesTo" => ["atlas", "continuation", "skeleton"], "systemKinds" => ["continuous"], "default" => 1e-6),
        Dict("key" => "signatureParamTol", "label" => "Signature parameter tolerance", "type" => "number", "group" => "continuation", "fieldId" => "signatureParamTolField", "inputId" => "signatureParamTol", "appliesTo" => ["continuation"], "default" => 1e-2),
        Dict("key" => "signatureStateTol", "label" => "Signature state tolerance", "type" => "number", "group" => "continuation", "fieldId" => "signatureStateTolField", "inputId" => "signatureStateTol", "appliesTo" => ["continuation"], "default" => 0.5),
        Dict("key" => "atlasMaxPeriod", "label" => "Atlas max period", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasMaxPeriodField", "inputId" => "atlasMaxPeriod", "appliesTo" => ["atlas"], "default" => 4),
        Dict("key" => "atlasReconSteps", "label" => "Atlas reconnaissance steps", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasReconStepsField", "inputId" => "atlasReconSteps", "appliesTo" => ["atlas"], "default" => 60),
        Dict("key" => "atlasReconPrecision", "label" => "Atlas reconnaissance precision", "type" => "optional_positive_number", "group" => "atlas", "fieldId" => "atlasReconPrecisionField", "inputId" => "atlasReconPrecision", "appliesTo" => ["atlas"], "defaultByKind" => Dict("continuous" => 1e-3, "discrete" => 1e-4)),
        Dict("key" => "atlasWindowMinSupport", "label" => "Atlas window min support", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasWindowMinSupportField", "inputId" => "atlasWindowMinSupport", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasWindowMergeGap", "label" => "Atlas window merge gap", "type" => "optional_nonnegative_int", "group" => "atlas", "fieldId" => "atlasWindowMergeGapField", "inputId" => "atlasWindowMergeGap", "appliesTo" => ["atlas"], "default" => 1),
        Dict("key" => "atlasSeedPointsPerWindow", "label" => "Atlas seed points per window", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasSeedPointsPerWindowField", "inputId" => "atlasSeedPointsPerWindow", "appliesTo" => ["atlas"], "default" => 4),
        Dict("key" => "atlasSeedBoxPadding", "label" => "Atlas seed box padding", "type" => "optional_positive_number", "group" => "atlas", "fieldId" => "atlasSeedBoxPaddingField", "inputId" => "atlasSeedBoxPadding", "appliesTo" => ["atlas"], "default" => 0.15),
        Dict("key" => "atlasSkeletonRetryBudget", "label" => "Atlas skeleton retry budget", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasSkeletonRetryBudgetField", "inputId" => "atlasSkeletonRetryBudget", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasContinuationRetryBudget", "label" => "Atlas continuation retry budget", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasContinuationRetryBudgetField", "inputId" => "atlasContinuationRetryBudget", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasMaxRefinementDepth", "label" => "Atlas max refinement depth", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasMaxRefinementDepthField", "inputId" => "atlasMaxRefinementDepth", "appliesTo" => ["atlas"], "default" => 2),
        Dict("key" => "atlasCoverageThreshold", "label" => "Atlas coverage threshold", "type" => "optional_positive_number", "group" => "atlas", "fieldId" => "atlasCoverageThresholdField", "inputId" => "atlasCoverageThreshold", "appliesTo" => ["atlas"], "default" => 0.75),
        Dict("key" => "atlasBranchSwitching", "label" => "Atlas branch switching", "type" => "bool", "group" => "atlas", "fieldId" => "atlasBranchSwitchingField", "inputId" => "atlasBranchSwitching", "appliesTo" => ["atlas"], "default" => true),
        Dict("key" => "atlasTimeBudget", "label" => "Atlas time budget", "type" => "optional_number", "group" => "atlas", "fieldId" => "atlasTimeBudgetField", "inputId" => "atlasTimeBudget", "appliesTo" => ["atlas"], "default" => nothing),
        Dict("key" => "threaded", "label" => "Threaded", "type" => "bool", "group" => "solver", "fieldId" => "threadedToggleField", "inputId" => "threadedToggle", "appliesTo" => ["atlas", "continuation", "skeleton", "codim2_curves"], "default" => Threads.nthreads() > 1),
        Dict("key" => "reuseNeighborSeeds", "label" => "Reuse neighbor seeds", "type" => "bool", "group" => "continuation", "fieldId" => "reuseNeighborSeedsField", "inputId" => "reuseNeighborSeeds", "appliesTo" => ["atlas", "continuation"], "systemKinds" => ["continuous"], "default" => false),
        Dict("key" => "trimToMinimalPeriod", "label" => "Trim to minimal period", "type" => "bool", "group" => "continuation", "fieldId" => "trimToMinimalPeriodField", "inputId" => "trimToMinimalPeriod", "appliesTo" => ["continuation"], "default" => false),
        Dict("key" => "basinsBifParam", "label" => "Basins parameter", "type" => "optional_number", "group" => "basins", "fieldId" => "basinsBifParamField", "inputId" => "basinsBifParam", "appliesTo" => ["basins"], "default" => nothing),
        Dict("key" => "gridXMin", "label" => "Grid x minimum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridXMinField", "inputId" => "gridXMin", "appliesTo" => ["basins"], "default" => -2.0),
        Dict("key" => "gridXMax", "label" => "Grid x maximum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridXMaxField", "inputId" => "gridXMax", "appliesTo" => ["basins"], "default" => 2.0),
        Dict("key" => "gridXSteps", "label" => "Grid x steps", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "gridXStepsField", "inputId" => "gridXSteps", "appliesTo" => ["basins"], "default" => 40),
        Dict("key" => "gridYMin", "label" => "Grid y minimum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridYMinField", "inputId" => "gridYMin", "appliesTo" => ["basins"], "default" => -2.0),
        Dict("key" => "gridYMax", "label" => "Grid y maximum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridYMaxField", "inputId" => "gridYMax", "appliesTo" => ["basins"], "default" => 2.0),
        Dict("key" => "gridYSteps", "label" => "Grid y steps", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "gridYStepsField", "inputId" => "gridYSteps", "appliesTo" => ["basins"], "default" => 40),
        Dict("key" => "basinsMaxPeriod", "label" => "Basins max period", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "basinsMaxPeriodField", "inputId" => "basinsMaxPeriod", "appliesTo" => ["basins"], "default" => 8),
        Dict("key" => "basinsPrecision", "label" => "Basins precision", "type" => "optional_positive_number", "group" => "basins", "fieldId" => "basinsPrecisionField", "inputId" => "basinsPrecision", "appliesTo" => ["basins"], "default" => 1e-4),
        Dict("key" => "basinsGridCache", "label" => "Basins cache", "type" => "bool", "group" => "basins", "fieldId" => "basinsGridCacheField", "inputId" => "basinsGridCache", "appliesTo" => ["basins"], "default" => true),
        Dict("key" => "mapAParam", "label" => "Map parameter A", "type" => "select", "group" => "map", "fieldId" => "mapAParamField", "inputId" => "mapAParam", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => ""),
        Dict("key" => "mapBParam", "label" => "Map parameter B", "type" => "select", "group" => "map", "fieldId" => "mapBParamField", "inputId" => "mapBParam", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => ""),
        Dict("key" => "mapALinkedParams", "label" => "Map linked parameters A", "type" => "multi_select", "group" => "map", "fieldId" => "mapALinkedParamsField", "inputId" => "mapALinkedParams", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => String[]),
        Dict("key" => "mapBLinkedParams", "label" => "Map linked parameters B", "type" => "multi_select", "group" => "map", "fieldId" => "mapBLinkedParamsField", "inputId" => "mapBLinkedParams", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => String[]),
        Dict("key" => "mapAMin", "label" => "Map A minimum", "type" => "optional_number", "group" => "map", "fieldId" => "mapAMinField", "inputId" => "mapAMin", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 0.0),
        Dict("key" => "mapAMax", "label" => "Map A maximum", "type" => "optional_number", "group" => "map", "fieldId" => "mapAMaxField", "inputId" => "mapAMax", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 1.0),
        Dict("key" => "mapASteps", "label" => "Map A steps", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapAStepsField", "inputId" => "mapASteps", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 30),
        Dict("key" => "mapBMin", "label" => "Map B minimum", "type" => "optional_number", "group" => "map", "fieldId" => "mapBMinField", "inputId" => "mapBMin", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 0.0),
        Dict("key" => "mapBMax", "label" => "Map B maximum", "type" => "optional_number", "group" => "map", "fieldId" => "mapBMaxField", "inputId" => "mapBMax", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 1.0),
        Dict("key" => "mapBSteps", "label" => "Map B steps", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapBStepsField", "inputId" => "mapBSteps", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 30),
        Dict("key" => "mapMaxPeriod", "label" => "Map max period", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapMaxPeriodField", "inputId" => "mapMaxPeriod", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => 8),
        Dict("key" => "mapDivergenceBailout", "label" => "Map divergence bailout", "type" => "bool", "group" => "map", "fieldId" => "mapDivergenceBailoutField", "inputId" => "mapDivergenceBailout", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => false),
        Dict("key" => "mapAmplitudeCutoff", "label" => "Map amplitude cutoff", "type" => "optional_positive_number", "group" => "map", "fieldId" => "mapAmplitudeCutoffField", "inputId" => "mapAmplitudeCutoff", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapDivergenceBailout", "equals" => true), "default" => 500.0),
        Dict("key" => "mapGridCache", "label" => "Map cache", "type" => "bool", "group" => "map", "fieldId" => "mapGridCacheField", "inputId" => "mapGridCache", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => true),
        Dict("key" => "mapAdaptiveRefinement", "label" => "Map adaptive refinement", "type" => "bool", "group" => "map", "fieldId" => "mapAdaptiveRefinementField", "inputId" => "mapAdaptiveRefinement", "appliesTo" => ["bifurcation_map"], "default" => false),
        Dict("key" => "mapAdaptiveBudget", "label" => "Map adaptive budget", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapAdaptiveBudgetField", "inputId" => "mapAdaptiveBudget", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => nothing),
        Dict("key" => "mapAdaptiveMaxDepth", "label" => "Map adaptive max depth", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapAdaptiveMaxDepthField", "inputId" => "mapAdaptiveMaxDepth", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => 1),
        Dict("key" => "mapAdaptiveMinConfidence", "label" => "Map adaptive min confidence", "type" => "optional_number", "group" => "map", "fieldId" => "mapAdaptiveMinConfidenceField", "inputId" => "mapAdaptiveMinConfidence", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => nothing),
        Dict("key" => "mapAdaptiveConfidenceDelta", "label" => "Map adaptive confidence delta", "type" => "optional_number", "group" => "map", "fieldId" => "mapAdaptiveConfidenceDeltaField", "inputId" => "mapAdaptiveConfidenceDelta", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => nothing),
        Dict("key" => "mapSeedMode", "label" => "Map seed mode", "type" => "select", "group" => "map", "fieldId" => "mapSeedModeField", "inputId" => "mapSeedMode", "appliesTo" => ["bifurcation_map"], "default" => "fixed"),
        Dict("key" => "mapNeighborTransient", "label" => "Neighbor transient", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTransientField", "inputId" => "mapNeighborTransient", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapSeedMode", "equals" => "neighbor_accelerated"), "default" => nothing),
        Dict("key" => "mapNeighborTileSizeA", "label" => "Neighbor tile size A", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTileSizeAField", "inputId" => "mapNeighborTileSizeA", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapSeedMode", "in" => ["neighbor_full", "neighbor_accelerated"]), "default" => nothing),
        Dict("key" => "mapNeighborTileSizeB", "label" => "Neighbor tile size B", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTileSizeBField", "inputId" => "mapNeighborTileSizeB", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapSeedMode", "in" => ["neighbor_full", "neighbor_accelerated"]), "default" => nothing),
        Dict("key" => "mapReuseNeighborSeeds", "label" => "Map reuse neighbor seeds", "type" => "bool", "group" => "map", "fieldId" => "mapReuseNeighborSeedsField", "inputId" => "mapReuseNeighborSeeds", "appliesTo" => ["bifurcation_map"], "default" => false, "compatOnly" => true),
        Dict("key" => "phaseTimeStart", "label" => "Phase time start", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTimeStartField", "inputId" => "phaseTimeStart", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 0.0),
        Dict("key" => "phaseTimeStop", "label" => "Phase time stop", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTimeStopField", "inputId" => "phaseTimeStop", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 1.0),
        Dict("key" => "phaseTailFraction", "label" => "Phase tail fraction", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTailFractionField", "inputId" => "phaseTailFraction", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 0.35),
        Dict("key" => "phasePoincareCrossings", "label" => "Phase Poincare crossings", "type" => "optional_positive_int", "group" => "phase", "fieldId" => "phasePoincareCrossingsField", "inputId" => "phasePoincareCrossings", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 50),
        Dict("key" => "phaseMaxSavedPoints", "label" => "Phase max saved points", "type" => "optional_nonnegative_int", "group" => "phase", "fieldId" => "phaseMaxSavedPointsField", "inputId" => "phaseMaxSavedPoints", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 5000),
        Dict("key" => "fileCache", "label" => "File cache", "type" => "bool", "group" => "analysis", "fieldId" => "fileCacheField", "inputId" => "fileCache", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "default" => true, "advanced" => true),
        Dict("key" => "cacheSalt", "label" => "Cache salt", "type" => "string", "group" => "analysis", "fieldId" => "cacheSaltField", "inputId" => "cacheSalt", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "default" => "", "advanced" => true),
        Dict("key" => "reltol", "label" => "ODE relative tolerance", "type" => "number", "group" => "solver", "fieldId" => "reltolField", "inputId" => "reltol", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "abstol", "label" => "ODE absolute tolerance", "type" => "number", "group" => "solver", "fieldId" => "abstolField", "inputId" => "abstol", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "minCrossingTime", "label" => "Minimum crossing time", "type" => "number", "group" => "solver", "fieldId" => "minCrossingTimeField", "inputId" => "minCrossingTime", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "systemKinds" => ["continuous"], "default" => 1e-6, "advanced" => true),
        Dict("key" => "odeJacobianMethod", "label" => "ODE Jacobian method", "type" => "select", "group" => "continuation", "fieldId" => "odeJacobianMethodField", "inputId" => "odeJacobianMethod", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "systemKinds" => ["continuous"], "default" => "finite_difference", "options" => [Dict("value" => "finite_difference", "label" => "Finite difference"), Dict("value" => "variational", "label" => "Variational")], "advanced" => true),
        Dict("key" => "detectBifurcation", "label" => "Detect bifurcation points", "type" => "bool", "group" => "continuation", "fieldId" => "detectBifurcationField", "inputId" => "detectBifurcation", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => true, "advanced" => true),
        Dict("key" => "searchMin", "label" => "Search minimum", "type" => "vector", "group" => "skeleton", "fieldId" => "searchMinField", "inputId" => "searchMin", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "searchMax", "label" => "Search maximum", "type" => "vector", "group" => "skeleton", "fieldId" => "searchMaxField", "inputId" => "searchMax", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "highPeriodMaxBranchesPerPeriod", "label" => "High-period max branches", "type" => "optional_positive_int", "group" => "continuation", "fieldId" => "highPeriodMaxBranchesPerPeriodField", "inputId" => "highPeriodMaxBranchesPerPeriod", "appliesTo" => ["continuation"], "default" => nothing, "advanced" => true),
        Dict("key" => "suggestionSteps", "label" => "Suggestion steps", "type" => "optional_nonnegative_int", "group" => "skeleton", "fieldId" => "suggestionStepsField", "inputId" => "suggestionSteps", "appliesTo" => ["continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "suggestionPrecision", "label" => "Suggestion precision", "type" => "optional_positive_number", "group" => "skeleton", "fieldId" => "suggestionPrecisionField", "inputId" => "suggestionPrecision", "appliesTo" => ["continuation", "skeleton"], "defaultByKind" => Dict("continuous" => 1e-3, "discrete" => 1e-4), "advanced" => true),
        Dict("key" => "branchDiagnosticMaxPoints", "label" => "Branch diagnostic max points", "type" => "optional_positive_int", "group" => "continuation", "fieldId" => "branchDiagnosticMaxPointsField", "inputId" => "branchDiagnosticMaxPoints", "appliesTo" => ["atlas", "continuation"], "default" => nothing, "advanced" => true),
        Dict("key" => "initialPoint", "label" => "Initial-point override", "type" => "vector", "group" => "analysis", "fieldId" => "initialPointField", "inputId" => "initialPoint", "appliesTo" => ["atlas", "continuation", "brute_force"], "default" => nothing, "advanced" => true),
        Dict("key" => "phaseMaxIters", "label" => "Phase max iterations", "type" => "optional_positive_int", "group" => "phase", "fieldId" => "phaseMaxItersField", "inputId" => "phaseMaxIters", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => nothing, "advanced" => true),
        Dict("key" => "basinsXIndex", "label" => "Basins x index", "type" => "int", "group" => "basins", "fieldId" => "basinsXIndexField", "inputId" => "basinsXIndex", "appliesTo" => ["basins"], "default" => 1, "advanced" => true),
        Dict("key" => "basinsYIndex", "label" => "Basins y index", "type" => "int", "group" => "basins", "fieldId" => "basinsYIndexField", "inputId" => "basinsYIndex", "appliesTo" => ["basins"], "default" => 2, "advanced" => true),
        Dict("key" => "basinsIcTemplate", "label" => "Basins initial-condition template", "type" => "vector", "group" => "basins", "fieldId" => "basinsIcTemplateField", "inputId" => "basinsIcTemplate", "appliesTo" => ["basins"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapPrecision", "label" => "Map precision", "type" => "number", "group" => "map", "fieldId" => "mapPrecisionField", "inputId" => "mapPrecision", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => 1e-4, "advanced" => true),
        Dict("key" => "mapIterations", "label" => "Map iterations", "type" => "int", "group" => "map", "fieldId" => "mapIterationsField", "inputId" => "mapIterations", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => 240, "advanced" => true),
        Dict("key" => "mapInitialPoint", "label" => "Map initial-point override", "type" => "vector", "group" => "map", "fieldId" => "mapInitialPointField", "inputId" => "mapInitialPoint", "appliesTo" => ["bifurcation_map", "lyapunov_field"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapMultiSeedInitialPoints", "label" => "Map multi-seed initial points", "type" => "matrix", "group" => "map", "fieldId" => "mapMultiSeedInitialPointsField", "inputId" => "mapMultiSeedInitialPoints", "appliesTo" => ["bifurcation_map"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapLyapunovEnabled", "label" => "Map Lyapunov overlay", "type" => "bool", "group" => "map", "fieldId" => "mapLyapunovEnabledField", "inputId" => "mapLyapunovEnabled", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => false, "advanced" => true),
        Dict("key" => "mapLyapunovIterations", "label" => "Map Lyapunov iterations", "type" => "int", "group" => "map", "fieldId" => "mapLyapunovIterationsField", "inputId" => "mapLyapunovIterations", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 0, "advanced" => true),
        Dict("key" => "mapLyapunovTransient", "label" => "Map Lyapunov transient", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapLyapunovTransientField", "inputId" => "mapLyapunovTransient", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => nothing, "advanced" => true),
        Dict("key" => "mapLyapunovPerturbation", "label" => "Map Lyapunov perturbation", "type" => "number", "group" => "map", "fieldId" => "mapLyapunovPerturbationField", "inputId" => "mapLyapunovPerturbation", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 1e-8, "advanced" => true),
        Dict("key" => "mapLyapunovNeutralTolerance", "label" => "Map Lyapunov neutral tolerance", "type" => "number", "group" => "map", "fieldId" => "mapLyapunovNeutralToleranceField", "inputId" => "mapLyapunovNeutralTolerance", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 1e-3, "advanced" => true),
        Dict("key" => "lyapunovPerturbation", "label" => "Lyapunov perturbation", "type" => "number", "group" => "lyapunov", "fieldId" => "lyapunovPerturbationField", "inputId" => "lyapunovPerturbation", "appliesTo" => ["lyapunov_diagram"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "lyapunovNeutralTolerance", "label" => "Lyapunov neutral tolerance", "type" => "number", "group" => "lyapunov", "fieldId" => "lyapunovNeutralToleranceField", "inputId" => "lyapunovNeutralTolerance", "appliesTo" => ["lyapunov_diagram"], "default" => 1e-3, "advanced" => true),
        Dict("key" => "lyapunovDivergenceCutoff", "label" => "Lyapunov divergence cutoff", "type" => "optional_positive_number", "group" => "lyapunov", "fieldId" => "lyapunovDivergenceCutoffField", "inputId" => "lyapunovDivergenceCutoff", "appliesTo" => ["lyapunov_diagram"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2TrackingTolerance", "label" => "Codim-2 tracking tolerance", "type" => "optional_positive_number", "group" => "codim2", "fieldId" => "codim2TrackingToleranceField", "inputId" => "codim2TrackingTolerance", "appliesTo" => ["codim2_curves"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2AnchorSecond", "label" => "Codim-2 anchor second value", "type" => "optional_number", "group" => "codim2", "fieldId" => "codim2AnchorSecondField", "inputId" => "codim2AnchorSecond", "appliesTo" => ["codim2_curves"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2AnchorCandidateIndex", "label" => "Codim-2 anchor candidate index", "type" => "int", "group" => "codim2", "fieldId" => "codim2AnchorCandidateIndexField", "inputId" => "codim2AnchorCandidateIndex", "appliesTo" => ["codim2_curves"], "default" => 1, "advanced" => true),
        Dict("key" => "codim2DiagnosticsMaxPoints", "label" => "Codim-2 diagnostics max points", "type" => "optional_nonnegative_int", "group" => "codim2", "fieldId" => "codim2DiagnosticsMaxPointsField", "inputId" => "codim2DiagnosticsMaxPoints", "appliesTo" => ["codim2_curves"], "default" => 200, "advanced" => true),
        Dict("key" => "codim2FallbackToStabilityFlips", "label" => "Codim-2 fallback to stability flips", "type" => "bool", "group" => "codim2", "fieldId" => "codim2FallbackToStabilityFlipsField", "inputId" => "codim2FallbackToStabilityFlips", "appliesTo" => ["codim2_curves"], "default" => true, "advanced" => true),
        Dict("key" => "spectrumMaxIters", "label" => "Spectrum max iterations", "type" => "optional_positive_int", "group" => "spectrum", "fieldId" => "spectrumMaxItersField", "inputId" => "spectrumMaxIters", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 10_000_000, "advanced" => true),
        Dict("key" => "atlasAdaptiveRecon", "label" => "Adaptive reconnaissance", "type" => "bool", "group" => "atlas", "fieldId" => "atlasAdaptiveReconField", "inputId" => "atlasAdaptiveRecon", "appliesTo" => ["atlas"], "default" => false, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconMaxDepth", "label" => "Adaptive reconnaissance max depth", "type" => "int", "group" => "atlas", "fieldId" => "atlasAdaptiveReconMaxDepthField", "inputId" => "atlasAdaptiveReconMaxDepth", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 1, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconMaxSamples", "label" => "Adaptive reconnaissance max samples", "type" => "int", "group" => "atlas", "fieldId" => "atlasAdaptiveReconMaxSamplesField", "inputId" => "atlasAdaptiveReconMaxSamples", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 24, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconConfidenceThreshold", "label" => "Adaptive reconnaissance confidence threshold", "type" => "number", "group" => "atlas", "fieldId" => "atlasAdaptiveReconConfidenceThresholdField", "inputId" => "atlasAdaptiveReconConfidenceThreshold", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 0.35, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconClosureGradientFactor", "label" => "Adaptive reconnaissance closure-gradient factor", "type" => "number", "group" => "atlas", "fieldId" => "atlasAdaptiveReconClosureGradientFactorField", "inputId" => "atlasAdaptiveReconClosureGradientFactor", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 0.75, "advanced" => true),
        Dict("key" => "atlasMaxTotalWindows", "label" => "Atlas max total windows", "type" => "int", "group" => "atlas", "fieldId" => "atlasMaxTotalWindowsField", "inputId" => "atlasMaxTotalWindows", "appliesTo" => ["atlas"], "default" => 64, "advanced" => true),
        Dict("key" => "atlasMaxTotalBranches", "label" => "Atlas max total branches", "type" => "int", "group" => "atlas", "fieldId" => "atlasMaxTotalBranchesField", "inputId" => "atlasMaxTotalBranches", "appliesTo" => ["atlas"], "default" => 128, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxEntries", "label" => "Atlas neighbor-seed max entries", "type" => "int", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxEntriesField", "inputId" => "atlasNeighborSeedMaxEntries", "appliesTo" => ["atlas"], "default" => 64, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxPoints", "label" => "Atlas neighbor-seed max points", "type" => "int", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxPointsField", "inputId" => "atlasNeighborSeedMaxPoints", "appliesTo" => ["atlas"], "default" => 8, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxDistanceFraction", "label" => "Atlas neighbor-seed max distance fraction", "type" => "number", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxDistanceFractionField", "inputId" => "atlasNeighborSeedMaxDistanceFraction", "appliesTo" => ["atlas"], "default" => 0.15, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingWindowFraction", "label" => "Atlas branch-switching window fraction", "type" => "number", "group" => "atlas", "fieldId" => "atlasBranchSwitchingWindowFractionField", "inputId" => "atlasBranchSwitchingWindowFraction", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 0.08, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingPerturbationScale", "label" => "Atlas branch-switching perturbation scale", "type" => "number", "group" => "atlas", "fieldId" => "atlasBranchSwitchingPerturbationScaleField", "inputId" => "atlasBranchSwitchingPerturbationScale", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 1e-3, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSpecialPoints", "label" => "Atlas branch-switching max special points", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxSpecialPointsField", "inputId" => "atlasBranchSwitchingMaxSpecialPoints", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 4, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSteps", "label" => "Atlas branch-switching max steps", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxStepsField", "inputId" => "atlasBranchSwitchingMaxSteps", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 120, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSeedCandidates", "label" => "Atlas branch-switching max seed candidates", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxSeedCandidatesField", "inputId" => "atlasBranchSwitchingMaxSeedCandidates", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 6, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxBranches", "label" => "Atlas branch-switching max branches", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxBranchesField", "inputId" => "atlasBranchSwitchingMaxBranches", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 4, "advanced" => true),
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

function _default_lyapunov_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    param_name = _as_string(get(defaults, "bifurcationParam", "the selected parameter"), "the selected parameter")
    param_min = get(defaults, "paramMin", nothing)
    param_max = get(defaults, "paramMax", nothing)
    interval_note = isnothing(param_min) || isnothing(param_max) ? "" : " over $(param_name) ∈ [$(param_min), $(param_max)]"
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-lyapunov-default",
        "label" => "Lyapunov: largest exponent sweep",
        "description" => "Estimate the largest Lyapunov exponent along the current default bifurcation sweep$(interval_note).",
        "analysisType" => "lyapunov_diagram",
        "runConfig" => Dict{String, Any}()
    )
end

function _default_lyapunov_field_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    a_param = _as_string(get(defaults, "mapAParam", "parameter A"), "parameter A")
    b_param = _as_string(get(defaults, "mapBParam", "parameter B"), "parameter B")
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-lyapunov-field-default",
        "label" => "Lyapunov field: direct 2D sweep",
        "description" => "Estimate the largest Lyapunov exponent directly over the default $(a_param) vs $(b_param) parameter plane without first computing a period map.",
        "analysisType" => "lyapunov_field",
        "runConfig" => Dict{String, Any}()
    )
end

function _default_codim2_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    a_param = _as_string(get(defaults, "mapAParam", "parameter A"), "parameter A")
    b_param = _as_string(get(defaults, "mapBParam", "parameter B"), "parameter B")
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-codim2-default",
        "label" => "Codim-2: traced curve overlay",
        "description" => "Trace codimension-2 curves over the $(a_param) vs $(b_param) heatmap using the current default map window.",
        "analysisType" => "codim2_curves",
        "runConfig" => Dict{String, Any}()
    )
end

function _default_power_spectrum_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    param_name = _as_string(get(defaults, "bifurcationParam", "the selected parameter"), "the selected parameter")
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-power-spectrum-default",
        "label" => "Power spectrum: time tail + FFT",
        "description" => "Integrate the current fixed-parameter state and show the retained time tail plus one-sided FFT spectrum. Add explicit $(param_name) values to compare a few parameter points in one run.",
        "analysisType" => "power_spectrum",
        "runConfig" => Dict{String, Any}()
    )
end

function _apply_workbench_extended_analysis_support!(specs::Vector{<:AbstractDict{<:AbstractString, <:Any}})
    for spec in specs
        supported = unique!(filter(!isempty, [lowercase(strip(_as_string(item, ""))) for item in get(spec, "supportedAnalyses", String[])]))
        if "lyapunov_diagram" ∉ supported
            push!(supported, "lyapunov_diagram")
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
        unique!(supported)
        spec["supportedAnalyses"] = supported

        defaults["lyapunovSteps"] = get(defaults, "lyapunovSteps", _as_int(get(defaults, "bfSteps", 160), 160))
        defaults["lyapunovIterations"] = get(defaults, "lyapunovIterations", _as_int(get(defaults, "bfIterations", 240), 240))
        defaults["lyapunovTransient"] = get(defaults, "lyapunovTransient", _as_int(get(defaults, "bfTransient", 180), 180))
        defaults["mapLyapunovIterations"] = get(defaults, "mapLyapunovIterations", get(defaults, "lyapunovIterations", _as_int(get(defaults, "mapIterations", 240), 240)))
        defaults["mapLyapunovTransient"] = get(defaults, "mapLyapunovTransient", get(defaults, "lyapunovTransient", _as_int(get(defaults, "bfTransient", 180), 180)))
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
        spec["analysisDefaults"] = defaults

        presets = Dict{String, Any}[Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(item)) for item in get(spec, "analysisPresets", Any[])]
        if !any(_as_string(get(item, "analysisType", ""), "") == "lyapunov_diagram" for item in presets)
            push!(presets, _default_lyapunov_preset(spec))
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
    allowed = Set{String}(["analysisParams", "mapReuseNeighborSeeds"])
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

function _colpitts_parameter_docs(; dynamic_beta::Bool=false)
    docs = Dict(
        "C1" => "Capacitor C1 in the Colpitts tank. The article sweeps it either together with C2 (C1=C2) or independently in 2D maps.",
        "C2" => "Capacitor C2 in the Colpitts tank. Equal-value C1=C2 sweeps and independent C1/C2 maps are both reported in the article.",
        "V1" => "First supply/bias voltage. Several article diagrams sweep V1 and V2 together.",
        "V2" => "Second supply/bias voltage. Several article diagrams sweep V1 and V2 together."
    )
    if !dynamic_beta
        docs["beta"] = "Transistor current gain β. The article includes direct β bifurcation diagrams for the simple and exponential variants."
    end
    return docs
end

function _colpitts_constructor_options(; simple::Bool=false, dynamic_beta::Bool=false)
    options = Dict{String, Any}[
        Dict("name" => "R1", "label" => "R1", "type" => "float", "default" => simple ? 425.0 : 425.0, "min" => 10.0, "max" => 2_000.0, "step" => 1.0, "description" => "Bias resistor in the Colpitts transistor network."),
        Dict("name" => "RL", "label" => "RL", "type" => "float", "default" => simple ? 33.0 : 33.0, "min" => 1.0, "max" => 500.0, "step" => 1.0, "description" => "Series loss / load resistance in the inductor branch."),
        Dict("name" => "L1", "label" => "L1", "type" => "float", "default" => 80e-6, "min" => 1e-6, "max" => 5e-3, "step" => 1e-6, "description" => "Tank inductance used by the Colpitts oscillator model."),
        Dict("name" => "V3", "label" => "V3", "type" => "float", "default" => 0.0, "min" => -5.0, "max" => 10.0, "step" => 0.05, "description" => "Base / bias offset voltage used inside the transistor current law. The standalone MATLAB phase-portrait script uses V3 = 2.5 V."),
        Dict("name" => "tspan_hint", "label" => "tspan hint", "type" => "float", "default" => 0.02, "min" => 1e-4, "max" => 0.2, "step" => 1e-4, "description" => "Suggested return-time scale for Poincaré searches and default phase-portrait integration windows.")
    ]

    if simple
        append!(options, Dict{String, Any}[
            Dict("name" => "RON", "label" => "RON", "type" => "float", "default" => 400.0, "min" => 1.0, "max" => 10_000.0, "step" => 1.0, "description" => "On-state resistance for the piecewise-linear BJT base current model."),
            Dict("name" => "VTH", "label" => "VTH", "type" => "float", "default" => 0.75, "min" => 0.0, "max" => 2.0, "step" => 0.01, "description" => "Piecewise-linear BJT conduction threshold voltage.")
        ])
    else
        append!(options, Dict{String, Any}[
            Dict("name" => "IS", "label" => "IS", "type" => "float", "default" => 1e-15, "min" => 1e-18, "max" => 1e-9, "step" => 1e-15, "description" => "BJT saturation current for the exponential collector-current model."),
            Dict("name" => "VT", "label" => "VT", "type" => "float", "default" => 26e-3, "min" => 1e-3, "max" => 0.1, "step" => 1e-3, "description" => "Thermal voltage used in the exponential BJT collector-current law.")
        ])
    end

    if dynamic_beta
        append!(options, Dict{String, Any}[
            Dict("name" => "beta_a", "label" => "β_a", "type" => "float", "default" => 328.82, "min" => 1.0, "max" => 1_000.0, "step" => 0.1, "description" => "Fitted numerator coefficient in the dynamic-β gain law."),
            Dict("name" => "beta_b", "label" => "β_b", "type" => "float", "default" => 0.00025, "min" => 1e-6, "max" => 0.1, "step" => 1e-5, "description" => "Current scale in the fitted dynamic-β law."),
            Dict("name" => "beta_c", "label" => "β_c", "type" => "float", "default" => 0.0034, "min" => 1e-5, "max" => 0.1, "step" => 1e-4, "description" => "High-current roll-off scale in the fitted dynamic-β law."),
            Dict("name" => "beta_floor", "label" => "β floor", "type" => "float", "default" => 1e-3, "min" => 0.0, "max" => 1.0, "step" => 1e-3, "description" => "Minimum dynamic β enforced to avoid division by zero in the exponential model.")
        ])
    end

    return options
end

function _colpitts_simple_phase_document_preset()
    return Dict(
        "id" => "colpitts_simple-phase-document",
        "label" => "Document phase portrait: standalone MATLAB setup",
        "description" => "Matches the standalone MATLAB Colpitts phase-portrait script: C1=C2=53 nF, β=200, V1=3 V, V2=0 V, V3=2.5 V, R1=400 Ω, RL=40 Ω, L1=100 µH, RON=100 Ω, with the final 5% of the trajectory and the last 10 Poincaré crossings retained.",
        "analysisType" => "phase_portrait",
        "systemOptions" => Dict(
            "R1" => 400.0,
            "RL" => 40.0,
            "L1" => 100e-6,
            "RON" => 100.0,
            "VTH" => 0.75,
            "V3" => 2.5,
            "tspan_hint" => 0.01
        ),
        "runConfig" => Dict(
            "analysisParams" => Dict("C1" => 53e-9, "C2" => 53e-9, "beta" => 200.0, "V1" => 3.0, "V2" => 0.0),
            "solver" => "tsit5",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 0.01,
            "phaseTailFraction" => 0.05,
            "phasePoincareCrossings" => 10,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-7,
            "abstol" => 1e-7
        )
    )
end

function _colpitts_simple_beta_continuation_run_config()
    return Dict(
        "analysisParams" => Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 120.0, "V1" => 5.0, "V2" => 5.0),
        "bifurcationParam" => "beta",
        "paramMin" => 100.0,
        "paramMax" => 135.0,
        "periods" => [1],
        "skeletonParams" => [120.0],
        "skeletonParam" => 120.0,
        "bfSteps" => 80,
        "bfIterations" => 180,
        "bfTransient" => 120,
        "solver" => "tsit5",
        "nInitial" => 6,
        "ds" => 0.5,
        "dsmax" => 1.0,
        "dsmin" => 1e-5,
        "maxSteps" => 120,
        "newtonTol" => 1e-4,
        "newtonMaxIter" => 50,
        "tol" => 1e-5,
        "maxIter" => 80,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 1,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.1,
        "reuseNeighborSeeds" => false,
        "searchMin" => [4.6, -0.95],
        "searchMax" => [5.8, -0.4]
    )
end

function _colpitts_voltage_cascade_run_config(; dynamic_beta::Bool=false)
    analysis_params = dynamic_beta ?
        Dict("C1" => 40e-9, "C2" => 40e-9, "V1" => 1.95, "V2" => 1.95) :
        Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 265.0, "V1" => 1.95, "V2" => 1.95)

    return Dict(
        "analysisParams" => analysis_params,
        "bifurcationParam" => "V1",
        "linkedBifurcationParams" => ["V2"],
        "paramMin" => 1.25,
        "paramMax" => 1.97,
        "periods" => [1, 2, 4],
        "skeletonParams" => [1.5, 1.85],
        "highPeriodSplitAt" => 2,
        "highPeriodSkeletons" => [1.95],
        "highPeriodMaxBranchesPerPeriod" => 1,
        "skeletonParam" => 1.95,
        "bfSteps" => 80,
        "bfIterations" => 220,
        "bfTransient" => 160,
        "solver" => "tsit5",
        "nInitial" => 8,
        "ds" => 0.01,
        "dsmax" => 0.03,
        "dsmin" => 1e-5,
        "maxSteps" => 220,
        "newtonTol" => 1e-6,
        "newtonMaxIter" => 40,
        "tol" => 1e-5,
        "maxIter" => 80,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 1,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.05,
        "reuseNeighborSeeds" => false,
        "searchMin" => [2.0, -0.82],
        "searchMax" => [2.8, -0.70]
    )
end

function _atlas_run_config(base::AbstractDict{<:AbstractString, <:Any}; overrides::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}())
    return Dict{String, Any}(merge(
        Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(base)),
        Dict(
            "atlasReconSteps" => 20,
            "atlasReconPrecision" => 1e-4,
            "atlasWindowMinSupport" => 2,
            "atlasWindowMergeGap" => 1,
            "atlasSeedPointsPerWindow" => 4,
            "atlasSeedBoxPadding" => 0.15,
            "atlasSkeletonRetryBudget" => 3,
            "atlasContinuationRetryBudget" => 3,
            "atlasMaxRefinementDepth" => 1,
            "atlasCoverageThreshold" => 0.2,
            "atlasBranchSwitching" => true,
            "threaded" => false
        ),
        Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(overrides))
    ))
end

function _henon_atlas_preset()
    run_config = _atlas_run_config(
        Dict(
            "analysisParams" => Dict("a" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.0,
            "paramMax" => 0.35,
            "periods" => [1],
            "bfSteps" => 24,
            "bfIterations" => 120,
            "bfTransient" => 80,
            "ds" => 0.01,
            "dsmax" => 0.03,
            "dsmin" => 1e-6,
            "maxSteps" => 160,
            "newtonTol" => 1e-10,
            "newtonMaxIter" => 40,
            "searchMin" => [-2.0, -1.0],
            "searchMax" => [2.0, 1.0],
            "reuseNeighborSeeds" => false
        )
    )
    return Dict(
        "id" => "henon-atlas-low-period",
        "label" => "Automatic atlas: low-period window",
        "description" => "Fast Hénon atlas preset for the low-period period-1 window near a ∈ [0, 0.35], intended as a reliable first atlas run.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

# Canonical Hénon parameters: the (a, b) = (1.4, 0.3) strange attractor and the
# a-cascade at b = 0.3 (Hénon 1976).
function _henon_continuation_preset()
    return Dict(
        "id" => "henon-continuation-period1",
        "label" => "Continuation: period-1 fixed point in a",
        "description" => "Pseudo-arclength continuation of the Hénon period-1 fixed point across a ∈ [0, 0.4] at b = 0.3, from the stable regime up to the first period-doubling near a ≈ 0.3675.",
        "analysisType" => "continuation",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.0,
            "paramMax" => 0.4,
            "periods" => [1],
            "skeletonParams" => [0.2],
            "skeletonParam" => 0.2,
            "maxBranchesPerPeriod" => 1,
            "searchMin" => [-2.0, -1.0],
            "searchMax" => [2.0, 1.0]
        )
    )
end

function _henon_brute_force_preset()
    return Dict(
        "id" => "henon-bf-cascade",
        "label" => "Brute force: a cascade",
        "description" => "Direct brute-force diagram of the Hénon period-doubling cascade in a ∈ [0, 1.4] at b = 0.3, rendering the route to the canonical strange attractor.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 1.0, "b" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.0,
            "paramMax" => 1.4,
            "bfSteps" => 240,
            "bfIterations" => 300,
            "bfTransient" => 250
        )
    )
end

function _henon_skeleton_preset()
    return Dict(
        "id" => "henon-skeleton-multi",
        "label" => "Skeleton: low-period orbits at a=1.4",
        "description" => "Newton-Raphson skeleton search at the canonical (a, b) = (1.4, 0.3), covering period-1, period-2 and period-4 orbits embedded in the strange attractor over (x, y) ∈ [-2, 2] × [-1, 1].",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 1.4, "b" => 0.3),
            "bifurcationParam" => "a",
            "skeletonParam" => 1.4,
            "periods" => [1, 2, 4],
            "nInitial" => 14,
            "tol" => 1e-10,
            "maxIter" => 80,
            "fdStep" => 1e-6,
            "searchMin" => [-2.0, -1.0],
            "searchMax" => [2.0, 1.0]
        )
    )
end

function _henon_basins_preset()
    return Dict(
        "id" => "henon-basins-attractor",
        "label" => "Basins: period-2 attractor vs escape at a=0.7",
        "description" => "Basin map at (a, b) = (0.7, 0.3), inside the period-2 window, over (x, y) ∈ [-2, 2] × [-1, 1]: initial conditions converging to the stable period-2 orbit (labelled 2) versus those that diverge to infinity (labelled 0). A periodic operating point is used so the converging basin is colour-distinguishable from escape (a chaotic point like a = 1.4 would label the attractor 0, the same as escape).",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.7, "b" => 0.3),
            "bifurcationParam" => "a",
            "basinsBifParam" => 0.7,
            "basinsMaxPeriod" => 8,
            "basinsPrecision" => 1e-4,
            "gridXMin" => -2.0,
            "gridXMax" => 2.0,
            "gridXSteps" => 80,
            "gridYMin" => -1.0,
            "gridYMax" => 1.0,
            "gridYSteps" => 80
        )
    )
end

function _henon_bif_map_preset()
    return Dict(
        "id" => "henon-map-a-b",
        "label" => "2D map: (a, b) periodicity diagram",
        "description" => "Classic two-parameter Hénon periodicity map sweeping the nonlinearity a against the dissipation b. The periodic tongues and the chaotic sea reproduce the textbook (a, b) diagram for the Hénon family.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 1.0, "b" => 0.3),
            "mapAParam" => "a",
            "mapBParam" => "b",
            "mapAMin" => 0.0,
            "mapAMax" => 1.4,
            "mapASteps" => 80,
            "mapBMin" => 0.0,
            "mapBMax" => 0.35,
            "mapBSteps" => 80,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 240
        )
    )
end

function _henon_presets()
    [
        _henon_atlas_preset(),
        _henon_continuation_preset(),
        _henon_brute_force_preset(),
        _henon_skeleton_preset(),
        _henon_basins_preset(),
        _henon_bif_map_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Buck converter (peak-current) presets — Iref drives the switching event; Ein
# is the input voltage. The period-1 orbit period-doubles as Iref increases.
_buck_base_params() = Dict("Iref" => 0.8, "Ein" => 10.0)

function _buck_atlas_preset()
    base = Dict{String, Any}(
        "analysisParams" => _buck_base_params(),
        "bifurcationParam" => "Iref",
        "paramMin" => 0.2,
        "paramMax" => 0.7,
        "periods" => [1],
        "bfSteps" => 32,
        "bfIterations" => 200,
        "bfTransient" => 150,
        "nInitial" => 6,
        "ds" => 0.005,
        "dsmax" => 0.02,
        "dsmin" => 1e-6,
        "maxSteps" => 200,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 35,
        "maxBranchesPerPeriod" => 1,
        "searchMin" => [0.0, 0.0],
        "searchMax" => [20.0, 5.0],
        "reuseNeighborSeeds" => false
    )
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 18,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.15,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "buck-atlas-period1-window",
        "label" => "Automatic atlas: period-1 window",
        "description" => "Conservative atlas preset for the stable period-1 window of the peak-current buck converter (Iref ∈ [0.2, 0.7]), intended as a reliable first atlas run before the period-doubling cascade.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _buck_continuation_preset()
    Dict(
        "id" => "buck-continuation-period1",
        "label" => "Continuation: period-1 orbit in Iref",
        "description" => "Pseudo-arclength continuation of the period-1 buck orbit across Iref ∈ [0.2, 0.8] at Ein = 10, tracing the regulated orbit up to its first period-doubling.",
        "analysisType" => "continuation",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "paramMin" => 0.2,
            "paramMax" => 0.8,
            "periods" => [1],
            "skeletonParams" => [0.5],
            "skeletonParam" => 0.5,
            "ds" => 0.005,
            "dsmax" => 0.02,
            "maxBranchesPerPeriod" => 1,
            "searchMin" => [0.0, 0.0],
            "searchMax" => [20.0, 5.0]
        )
    )
end

function _buck_brute_force_preset()
    Dict(
        "id" => "buck-bf-cascade",
        "label" => "Brute force: Iref cascade",
        "description" => "Direct brute-force diagram of the period-doubling cascade in the reference current Iref ∈ [0.2, 1.2] at Ein = 10.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "paramMin" => 0.2,
            "paramMax" => 1.2,
            "bfSteps" => 200,
            "bfIterations" => 260,
            "bfTransient" => 200
        )
    )
end

function _buck_skeleton_preset()
    Dict(
        "id" => "buck-skeleton-multi",
        "label" => "Skeleton: low-period orbits at Iref=0.8",
        "description" => "Newton-Raphson skeleton search at Iref = 0.8, Ein = 10, covering period-1, period-2 and period-3 buck orbits over the (i, v) state box [0, 20] × [0, 5].",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "skeletonParam" => 0.8,
            "periods" => [1, 2, 3],
            "nInitial" => 10,
            "tol" => 1e-9,
            "maxIter" => 60,
            "fdStep" => 1e-6,
            "searchMin" => [0.0, 0.0],
            "searchMax" => [20.0, 5.0]
        )
    )
end

function _buck_basins_preset()
    Dict(
        "id" => "buck-basins-attractors",
        "label" => "Basins: attractors at Iref=0.8",
        "description" => "Basin-of-attraction map of the buck converter at Iref = 0.8, Ein = 10 over the (i, v) initial-condition box [0, 20] × [0, 3], distinguishing the coexisting switching orbits.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "basinsBifParam" => 0.8,
            "basinsMaxPeriod" => 6,
            "basinsPrecision" => 1e-4,
            "gridXMin" => 0.0,
            "gridXMax" => 20.0,
            "gridXSteps" => 60,
            "gridYMin" => 0.0,
            "gridYMax" => 3.0,
            "gridYSteps" => 60
        )
    )
end

function _buck_bif_map_preset()
    Dict(
        "id" => "buck-map-iref-ein",
        "label" => "2D map: (Iref, Ein)",
        "description" => "Two-parameter periodicity map sweeping the reference current Iref against the input voltage Ein, showing how the period-doubling structure shifts with supply voltage.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "mapAParam" => "Iref",
            "mapBParam" => "Ein",
            "mapAMin" => 0.2,
            "mapAMax" => 1.2,
            "mapASteps" => 70,
            "mapBMin" => 8.0,
            "mapBMax" => 16.0,
            "mapBSteps" => 60,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-4,
            "mapIterations" => 260
        )
    )
end

function _buck_presets()
    [
        _buck_atlas_preset(),
        _buck_continuation_preset(),
        _buck_brute_force_preset(),
        _buck_skeleton_preset(),
        _buck_basins_preset(),
        _buck_bif_map_preset()
    ]
end

function _colpitts_simple_atlas_preset()
    run_config = _atlas_run_config(
        _colpitts_simple_beta_continuation_run_config();
        overrides=Dict(
            "bfSteps" => 32,
            "bfIterations" => 120,
            "bfTransient" => 90,
            "atlasReconSteps" => 18,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.15,
            "atlasBranchSwitching" => false,
            "maxBranchesPerPeriod" => 1
        )
    )
    return Dict(
        "id" => "colpitts_simple-atlas-beta-window",
        "label" => "Automatic atlas: β period-1 window",
        "description" => "Continuation-friendly atlas preset for the simple Colpitts β sweep over the validated low-β period-1 window.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _colpitts_exponential_atlas_preset()
    run_config = _atlas_run_config(
        _colpitts_voltage_cascade_run_config();
        overrides=Dict(
            "periods" => [1],
            "bfSteps" => 28,
            "bfIterations" => 140,
            "bfTransient" => 105,
            "nInitial" => 6,
            "ds" => 0.008,
            "dsmax" => 0.02,
            "maxSteps" => 160,
            "newtonTol" => 1e-5,
            "newtonMaxIter" => 45,
            "tol" => 1e-5,
            "maxIter" => 60,
            "atlasReconSteps" => 18,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.1,
            "atlasBranchSwitching" => false,
            "maxBranchesPerPeriod" => 1
        )
    )
    return Dict(
        "id" => "colpitts_exponential-atlas-voltage-window",
        "label" => "Automatic atlas: V1=V2 period-1 window",
        "description" => "Conservative atlas preset for the exponential Colpitts voltage sweep over the validated continuation-friendly period-1 window.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _colpitts_dynamic_beta_atlas_preset()
    run_config = _atlas_run_config(
        _colpitts_voltage_cascade_run_config(; dynamic_beta=true);
        overrides=Dict(
            "periods" => [1],
            "bfSteps" => 28,
            "bfIterations" => 140,
            "bfTransient" => 105,
            "nInitial" => 6,
            "ds" => 0.008,
            "dsmax" => 0.02,
            "maxSteps" => 160,
            "newtonTol" => 1e-5,
            "newtonMaxIter" => 45,
            "tol" => 1e-5,
            "maxIter" => 60,
            "atlasReconSteps" => 18,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.1,
            "atlasBranchSwitching" => false,
            "maxBranchesPerPeriod" => 1
        )
    )
    return Dict(
        "id" => "colpitts_dynamic_beta-atlas-voltage-window",
        "label" => "Automatic atlas: V1=V2 period-1 window",
        "description" => "Conservative atlas preset for the dynamic-β Colpitts voltage sweep over the validated continuation-friendly period-1 window.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _vilnius_atlas_preset()
    run_config = _atlas_run_config(
        Dict(
            "bifurcationParam" => "a",
            "analysisParams" => Dict("a" => 0.2, "b" => 30.0, "ε" => 0.2),
            "paramMin" => 0.08,
            "paramMax" => 0.28,
            "periods" => [1],
            "bfSteps" => 24,
            "bfIterations" => 140,
            "bfTransient" => 110,
            "solver" => "tsit5",
            "nInitial" => 4,
            "ds" => 0.002,
            "dsmax" => 0.006,
            "dsmin" => 1e-7,
            "maxSteps" => 180,
            "newtonTol" => 1e-6,
            "newtonMaxIter" => 35,
            "tol" => 1e-5,
            "maxIter" => 24,
            "fdStep" => 1e-6,
            "maxBranchesPerPeriod" => 1,
            "reuseNeighborSeeds" => true,
            "searchMin" => [-70.0, 15.0],
            "searchMax" => [-20.0, 30.0]
        );
        overrides=Dict(
            "atlasReconSteps" => 16,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.1,
            "atlasBranchSwitching" => false
        )
    )
    return Dict(
        "id" => "vilnius-atlas-period1-window",
        "label" => "Automatic atlas: period-1 window",
        "description" => "Lightweight atlas preset for the Vilnius oscillator over a continuation-friendly period-1 interval.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

# Vilnius oscillator presets (continuous; Poincaré section y = 0). Sweep a at the
# paper's (b, ε) = (30, 0.2); the cascade lives in a ∈ [0.05, 0.6].
_vilnius_base_params() = Dict("a" => 0.2, "b" => 30.0, "ε" => 0.2)

function _vilnius_continuation_preset()
    Dict(
        "id" => "vilnius-continuation-period1",
        "label" => "Continuation: period-1 limit cycle in a",
        "description" => "Pseudo-arclength continuation of the Poincaré period-1 fixed point across a ∈ [0.08, 0.28] at (b, ε) = (30, 0.2), inside the validated continuation-friendly window.",
        "analysisType" => "continuation",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "bifurcationParam" => "a",
            "paramMin" => 0.08,
            "paramMax" => 0.28,
            "periods" => [1],
            "skeletonParams" => [0.2],
            "skeletonParam" => 0.2,
            "solver" => "tsit5",
            "ds" => 0.002,
            "dsmax" => 0.006,
            "dsmin" => 1e-7,
            "maxSteps" => 400,
            "newtonTol" => 1e-6,
            "newtonMaxIter" => 35,
            "maxBranchesPerPeriod" => 1,
            "searchMin" => [-70.0, 15.0],
            "searchMax" => [-20.0, 30.0]
        )
    )
end

function _vilnius_brute_force_preset()
    Dict(
        "id" => "vilnius-bf-cascade",
        "label" => "Brute force: a cascade",
        "description" => "Poincaré-section brute-force diagram across a ∈ [0.05, 0.6] at (b, ε) = (30, 0.2), rendering the period-doubling route to chaos reported in the paper.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "bifurcationParam" => "a",
            "paramMin" => 0.05,
            "paramMax" => 0.6,
            "bfSteps" => 180,
            "bfIterations" => 360,
            "bfTransient" => 300,
            "solver" => "tsit5"
        )
    )
end

function _vilnius_skeleton_preset()
    Dict(
        "id" => "vilnius-skeleton-period1",
        "label" => "Skeleton: period-1 orbit at a=0.2",
        "description" => "Newton-Raphson skeleton search at a = 0.2, (b, ε) = (30, 0.2), locating the stable period-1 Poincaré fixed point over the (x, z) section box [-70, -20] × [15, 30].",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "bifurcationParam" => "a",
            "skeletonParam" => 0.2,
            "periods" => [1],
            "nInitial" => 6,
            "tol" => 1e-6,
            "maxIter" => 40,
            "fdStep" => 1e-6,
            "solver" => "tsit5",
            "searchMin" => [-70.0, 15.0],
            "searchMax" => [-20.0, 30.0]
        )
    )
end

function _vilnius_phase_portrait_preset()
    Dict(
        "id" => "vilnius-phase-chaotic",
        "label" => "Phase portrait: chaotic attractor",
        "description" => "Vilnius attractor at a = 0.55, (b, ε) = (30, 0.2), integrated over many return times (the section return scale is ≈ 20) and showing the last 50% of the trajectory with up to 30 Poincaré crossings.",
        "analysisType" => "phase_portrait",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.55, "b" => 30.0, "ε" => 0.2),
            "solver" => "tsit5",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 600.0,
            "phaseTailFraction" => 0.5,
            "phasePoincareCrossings" => 30,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-8,
            "abstol" => 1e-8
        )
    )
end

function _vilnius_bif_map_preset()
    Dict(
        "id" => "vilnius-map-a-b",
        "label" => "2D map: (a, b) at ε=0.2",
        "description" => "Two-parameter periodicity map sweeping the feedback parameter a against the bias b with ε = 0.2 fixed, mapping how the cascade structure shifts with the z-subsystem bias.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "mapAParam" => "a",
            "mapBParam" => "b",
            "mapAMin" => 0.05,
            "mapAMax" => 0.6,
            "mapASteps" => 60,
            "mapBMin" => 20.0,
            "mapBMax" => 40.0,
            "mapBSteps" => 50,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 200,
            "solver" => "tsit5"
        )
    )
end

function _vilnius_presets()
    [
        _vilnius_atlas_preset(),
        _vilnius_continuation_preset(),
        _vilnius_brute_force_preset(),
        _vilnius_skeleton_preset(),
        _vilnius_phase_portrait_preset(),
        _vilnius_bif_map_preset()
    ]
end

function _colpitts_article_presets(model_id::AbstractString; dynamic_beta::Bool=false)
    shared_params = dynamic_beta ? Dict("C1" => 40e-9, "C2" => 40e-9, "V1" => 5.0, "V2" => 5.0) : Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 265.0, "V1" => 5.0, "V2" => 5.0)
    continuation_run_config = if dynamic_beta || model_id == "colpitts_exponential"
        _colpitts_voltage_cascade_run_config(; dynamic_beta=dynamic_beta)
    elseif model_id == "colpitts_simple"
        _colpitts_simple_beta_continuation_run_config()
    else
        Dict(
            "analysisParams" => shared_params,
            "bifurcationParam" => "beta",
            "paramMin" => 100.0,
            "paramMax" => 300.0,
            "periods" => [1, 2],
            "skeletonParams" => [160.0, 220.0, 280.0],
            "skeletonParam" => 220.0,
            "solver" => "tsit5"
        )
    end
    shared_c_map = Dict(
        "analysisParams" => shared_params,
        "mapAParam" => "C1",
        "mapBParam" => "C2",
        "mapAMin" => 30e-9,
        "mapAMax" => 60e-9,
        "mapASteps" => 100,
        "mapBMin" => 30e-9,
        "mapBMax" => 60e-9,
        "mapBSteps" => 100,
        "mapMaxPeriod" => 10,
        "mapPrecision" => 1e-3,
        "mapIterations" => 180,
        "solver" => "tsit5"
    )

    presets = Dict{String, Any}[
        Dict(
            "id" => "$(model_id)-continuation-article",
            "label" => dynamic_beta ? "Article continuation: V1=V2 sweep (P1→P4 cascade)" : model_id == "colpitts_simple" ? "Article continuation: β sweep (continuable P1 window)" : model_id == "colpitts_exponential" ? "Article continuation: V1=V2 sweep (P1→P4 cascade)" : "Article continuation: β sweep",
            "description" => dynamic_beta ? "Continuation-only tracing for the dynamic-β article voltage sweep, using linked V1=V2 continuation settings validated to recover the period-1, period-2, and period-4 branches." : model_id == "colpitts_simple" ? "Continuation-only tracing for the low-β period-1 window of the article's β sweep, using tuned tolerances that converge reliably." : model_id == "colpitts_exponential" ? "Continuation-only tracing for the exponential-model article voltage sweep, using linked V1=V2 continuation settings validated through period 4." : "Continuation-only branch tracing for the article's direct β bifurcation diagram.",
            "analysisType" => "continuation",
            "runConfig" => continuation_run_config
        ),
        Dict(
            "id" => "$(model_id)-map-c1-c2-article",
            "label" => "Article map: C1 vs C2 (30–60 nF)",
            "description" => "Matches the article's fixed-bias C1/C2 bifurcation map setup (V1=V2=5 V; C1 and C2 varied independently from 30 to 60 nF).",
            "analysisType" => "bifurcation_map",
            "runConfig" => shared_c_map
        )
    ]

    if !dynamic_beta
        push!(presets, Dict(
            "id" => "$(model_id)-map-beta-cequal-article",
            "label" => "Article map: β vs C1=C2",
            "description" => "Matches the article's equal-capacitance β map setup (V1=V2=5 V; β varies against a linked C1=C2 sweep).",
            "analysisType" => "bifurcation_map",
            "runConfig" => Dict(
                "analysisParams" => shared_params,
                "mapAParam" => "C1",
                "mapBParam" => "beta",
                "mapALinkedParams" => ["C2"],
                "mapAMin" => 20e-9,
                "mapAMax" => 70e-9,
                "mapASteps" => 100,
                "mapBMin" => 100.0,
                "mapBMax" => 300.0,
                "mapBSteps" => 100,
                "mapMaxPeriod" => 10,
                "mapPrecision" => 1e-3,
                "mapIterations" => 180,
                "solver" => "tsit5"
            )
        ))
    end

    push!(presets, Dict(
        "id" => "$(model_id)-bf-cequal-article",
        "label" => "Article diagram: C1=C2 sweep",
        "description" => "Reproduces the article's equal-capacitance brute-force sweep by varying C1 and locking C2 to the same value over 30–60 nF.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => shared_params,
            "bifurcationParam" => "C1",
            "linkedBifurcationParams" => ["C2"],
            "paramMin" => 30e-9,
            "paramMax" => 60e-9,
            "bfSteps" => 100,
            "bfIterations" => 150,
            "bfTransient" => 100,
            "solver" => "tsit5"
        )
    ))

    if !dynamic_beta
        pushfirst!(presets, Dict(
            "id" => "$(model_id)-bf-beta-article",
            "label" => "Article diagram: β sweep",
            "description" => "Uses the article's fixed C1=C2=40 nF, V1=V2=5 V setup for the direct β bifurcation diagram.",
            "analysisType" => "brute_force",
            "runConfig" => Dict(
                "analysisParams" => shared_params,
                "bifurcationParam" => "beta",
                "paramMin" => 100.0,
                "paramMax" => 300.0,
                "bfSteps" => 120,
                "bfIterations" => 180,
                "bfTransient" => 120,
                "solver" => "tsit5"
            )
        ))
    end

    if model_id == "colpitts_simple"
        push!(presets, _colpitts_simple_phase_document_preset())
    end

    # Skeleton preset (all models): a single Newton search at the validated
    # continuation seed point, reusing the continuation config's section box.
    push!(presets, Dict(
        "id" => "$(model_id)-skeleton-period1",
        "label" => "Skeleton: period-1 orbit at the continuation seed",
        "description" => "Newton-Raphson skeleton search for the period-1 Poincaré fixed point at the validated continuation seed ($(continuation_run_config["bifurcationParam"]) = $(continuation_run_config["skeletonParam"])), reusing the article continuation's section search box.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => continuation_run_config["analysisParams"],
            "bifurcationParam" => continuation_run_config["bifurcationParam"],
            "skeletonParam" => continuation_run_config["skeletonParam"],
            "periods" => [1],
            "nInitial" => 6,
            "tol" => 1e-5,
            "maxIter" => 60,
            "fdStep" => 1e-6,
            "solver" => "tsit5",
            "searchMin" => continuation_run_config["searchMin"],
            "searchMax" => continuation_run_config["searchMax"]
        )
    ))

    # Phase portrait for the exponential / dynamic-β models near the chaotic end
    # of the V1=V2 voltage cascade. (The simple model has its own MATLAB-matched
    # document phase-portrait preset above.)
    if model_id != "colpitts_simple"
        phase_params = dynamic_beta ?
            Dict("C1" => 40e-9, "C2" => 40e-9, "V1" => 1.95, "V2" => 1.95) :
            Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 265.0, "V1" => 1.95, "V2" => 1.95)
        push!(presets, Dict(
            "id" => "$(model_id)-phase-chaotic",
            "label" => "Phase portrait: chaotic attractor (V1=V2≈1.95)",
            "description" => "Colpitts attractor near the chaotic end of the V1=V2 voltage cascade (V1=V2=1.95 V, C1=C2=40 nF), integrated over the LC timescale (≈12 µs return) and showing the last 10% of the trajectory with up to 20 Poincaré crossings.",
            "analysisType" => "phase_portrait",
            "runConfig" => Dict(
                "analysisParams" => phase_params,
                "solver" => "tsit5",
                "phaseTimeStart" => 0.0,
                "phaseTimeStop" => 0.01,
                "phaseTailFraction" => 0.1,
                "phasePoincareCrossings" => 20,
                "phaseMaxSavedPoints" => 0,
                "reltol" => 1e-7,
                "abstol" => 1e-7
            )
        ))
    end

    return presets
end

# ──────────────────────────────────────────────────────────────────────────────
# Ikeda map presets
#
# All parameter windows below are taken from / consistent with:
#   K. Ikeda, Opt. Commun. 30 (1979) 257; Ikeda–Daido–Akimoto, Phys. Rev.
#   Lett. 45 (1980) 709; Hammel–Jones–Moloney, J. Opt. Soc. Am. B 2 (1985) 552.
# The (a, b) = (0.4, 6) phase-law constants are the standard ones used in the
# 1985 paper and reproduced throughout the chaos literature (e.g. Sprott,
# *Chaos and Time-Series Analysis*, OUP 2003).
# ──────────────────────────────────────────────────────────────────────────────

function _ikeda_default_run_config()
    Dict(
        "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
        "bifurcationParam" => "u",
        "paramMin" => 0.5,
        "paramMax" => 0.95,
        "periods" => [1, 2, 4],
        "skeletonParams" => [0.55, 0.7, 0.85],
        "skeletonParam" => 0.85,
        "bfSteps" => 140,
        "bfIterations" => 260,
        "bfTransient" => 200,
        "nInitial" => 8,
        "solver" => "auto",
        "ds" => 0.01,
        "dsmax" => 0.04,
        "dsmin" => 1e-6,
        "maxSteps" => 400,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 40,
        "tol" => 1e-10,
        "maxIter" => 60,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 3,
        "reuseNeighborSeeds" => false,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.2,
        "searchMin" => [-1.0, -2.5],
        "searchMax" => [2.0, 1.0]
    )
end

function _ikeda_continuation_preset()
    cfg = _ikeda_default_run_config()
    cfg["paramMin"] = 0.3
    cfg["paramMax"] = 0.75
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [0.55]
    cfg["skeletonParam"] = 0.55
    Dict(
        "id" => "ikeda-continuation-period1",
        "label" => "Continuation: period-1 fixed point in u",
        "description" => "Pseudo-arclength continuation of the period-1 Ikeda fixed point across u ∈ [0.3, 0.75], from the stable regime into the first Neimark–Sacker / period-doubling region.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _ikeda_atlas_preset()
    base = _ikeda_default_run_config()
    base["paramMin"] = 0.3
    base["paramMax"] = 0.7
    base["periods"] = [1]
    base["bfSteps"] = 32
    base["bfIterations"] = 200
    base["bfTransient"] = 150
    base["maxBranchesPerPeriod"] = 1
    base["reuseNeighborSeeds"] = false
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 18,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "ikeda-atlas-period1-window",
        "label" => "Automatic atlas: period-1 window",
        "description" => "Conservative atlas preset for the stable Ikeda fixed-point window u ∈ [0.3, 0.7], intended as a reliable first atlas run before the cascade.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _ikeda_brute_force_preset()
    Dict(
        "id" => "ikeda-bf-cascade",
        "label" => "Brute force: u cascade",
        "description" => "Direct brute-force diagram of the period-doubling cascade in u with the canonical (a, b) = (0.4, 6) phase law (Hammel–Jones–Moloney 1985).",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "bifurcationParam" => "u",
            "paramMin" => 0.5,
            "paramMax" => 0.95,
            "bfSteps" => 220,
            "bfIterations" => 300,
            "bfTransient" => 250
        )
    )
end

function _ikeda_skeleton_preset()
    Dict(
        "id" => "ikeda-skeleton-multi",
        "label" => "Skeleton: low-period orbits at u=0.85",
        "description" => "Newton-Raphson skeleton search at u = 0.85, covering period-1, period-2 and period-4 orbits inside the chaotic region.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "bifurcationParam" => "u",
            "skeletonParam" => 0.85,
            "periods" => [1, 2, 4],
            "nInitial" => 14,
            "tol" => 1e-10,
            "maxIter" => 80,
            "fdStep" => 1e-6,
            "searchMin" => [-1.0, -2.5],
            "searchMax" => [2.0, 1.0]
        )
    )
end

function _ikeda_basins_preset()
    Dict(
        "id" => "ikeda-basins-multistable",
        "label" => "Basins: coexisting attractors at u=0.85",
        "description" => "Basin-of-attraction map of the Ikeda multistable regime at u = 0.85 over (x, y) ∈ [-1, 2] × [-2.5, 1]. The stable period-1 fixed point (labelled 1 in the map) coexists with the chaotic attractor (labelled 0 because the brute-force period detector does not classify aperiodic orbits). See Hammel–Jones–Moloney 1985 for the documented multistability in this parameter range.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "bifurcationParam" => "u",
            "basinsBifParam" => 0.85,
            "basinsMaxPeriod" => 8,
            "basinsPrecision" => 1e-4,
            "gridXMin" => -1.0,
            "gridXMax" => 2.0,
            "gridXSteps" => 80,
            "gridYMin" => -2.5,
            "gridYMax" => 1.0,
            "gridYSteps" => 80
        )
    )
end

function _ikeda_bif_map_preset()
    Dict(
        "id" => "ikeda-map-u-b",
        "label" => "2D map: (u, b) at a=0.4",
        "description" => "Two-parameter periodicity map sweeping the loss u against the phase-law denominator b, with a = 0.4 held fixed.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "mapAParam" => "u",
            "mapBParam" => "b",
            "mapAMin" => 0.4,
            "mapAMax" => 0.95,
            "mapASteps" => 80,
            "mapBMin" => 4.0,
            "mapBMax" => 8.0,
            "mapBSteps" => 80,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 220
        )
    )
end

function _ikeda_presets()
    [
        _ikeda_atlas_preset(),
        _ikeda_continuation_preset(),
        _ikeda_brute_force_preset(),
        _ikeda_skeleton_preset(),
        _ikeda_basins_preset(),
        _ikeda_bif_map_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Rössler oscillator presets
#
# Canonical reference for the cascade values of c at (a, b) = (0.2, 0.2):
#   O. E. Rössler, Phys. Lett. A 57 (1976) 397.
# The progression "c ≈ 2.5 / 3.5 / 4.0 / 4.23 / 4.6 / 5.7"
# (period-1 → 2 → 4 → chaos onset → period-3 window → developed chaos)
# is documented across Strogatz (2015) and Sprott (2003).
# Poincaré section y = 0 upward, projecting onto (x, z), is the textbook choice.
# ──────────────────────────────────────────────────────────────────────────────

function _rossler_default_run_config()
    Dict(
        "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
        "bifurcationParam" => "c",
        "paramMin" => 2.0,
        "paramMax" => 6.0,
        "periods" => [1, 2, 4],
        "skeletonParams" => [2.5, 3.5, 4.0, 5.7],
        "skeletonParam" => 5.7,
        "highPeriodSplitAt" => 2,
        "highPeriodSkeletons" => [5.7],
        "bfSteps" => 120,
        "bfIterations" => 200,
        "bfTransient" => 150,
        "nInitial" => 6,
        "solver" => "tsit5",
        "ds" => 0.01,
        "dsmax" => 0.04,
        "dsmin" => 1e-6,
        "maxSteps" => 400,
        "newtonTol" => 1e-8,
        "newtonMaxIter" => 30,
        "tol" => 1e-6,
        "maxIter" => 40,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => true,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.5,
        # The Poincaré section y = 0 with direction = :up samples the orbit at
        # the x > 0 side of the y-zero plane (since dy/dt = x + a·y so upward
        # crossing requires x > 0). At c = 2.5 the period-1 sits at (4.58, 1.53);
        # the chaotic attractor extends to roughly x ∈ [4, 10] and z ∈ [0.3, 6].
        "searchMin" => [3.0, 0.2],
        "searchMax" => [11.0, 7.0]
    )
end

function _rossler_continuation_preset()
    cfg = _rossler_default_run_config()
    cfg["paramMin"] = 2.0
    cfg["paramMax"] = 3.0
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [2.5]
    cfg["skeletonParam"] = 2.5
    cfg["maxBranchesPerPeriod"] = 1
    Dict(
        "id" => "rossler-continuation-period1",
        "label" => "Continuation: period-1 limit cycle in c",
        "description" => "Pseudo-arclength continuation of the Poincaré period-1 fixed point across c ∈ [2.0, 3.0] at (a, b) = (0.2, 0.2), entirely inside the pre-cascade stable window.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _rossler_atlas_preset()
    base = _rossler_default_run_config()
    base["paramMin"] = 2.0
    base["paramMax"] = 3.0
    base["periods"] = [1]
    base["bfSteps"] = 24
    base["bfIterations"] = 140
    base["bfTransient"] = 110
    base["nInitial"] = 4
    base["ds"] = 0.005
    base["dsmax"] = 0.02
    base["maxSteps"] = 200
    base["maxBranchesPerPeriod"] = 1
    base["reuseNeighborSeeds"] = true
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 16,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "rossler-atlas-period1-window",
        "label" => "Automatic atlas: period-1 window",
        "description" => "Conservative atlas preset over c ∈ [2.0, 3.0] at (a, b) = (0.2, 0.2), staying in the pre-cascade period-1 window for a reliable first atlas run.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _rossler_brute_force_preset()
    Dict(
        "id" => "rossler-bf-cascade",
        "label" => "Brute force: c cascade",
        "description" => "Poincaré-section brute-force diagram across c ∈ [2.0, 6.0] at (a, b) = (0.2, 0.2). Designed to render the textbook period-doubling cascade and the period-3 window near c ≈ 4.6.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
            "bifurcationParam" => "c",
            "paramMin" => 2.0,
            "paramMax" => 6.0,
            "bfSteps" => 180,
            "bfIterations" => 260,
            "bfTransient" => 200,
            "solver" => "tsit5"
        )
    )
end

function _rossler_skeleton_preset()
    Dict(
        "id" => "rossler-skeleton-stable-p1",
        "label" => "Skeleton: stable period-1 orbit at c=2.5",
        "description" => "Newton-Raphson skeleton search at c = 2.5, just before the first period-doubling. With the y = 0 upward-direction Poincaré section the period-1 fixed point sits at (x, z) ≈ (4.58, 1.53) (the upward crossings happen on the x > 0 side because dy/dt = x at y = 0), well within Newton's basin of convergence and reliably found from a coarse seed grid. Deeper into the cascade (c ≳ 3.0) the period-1 becomes unstable and Newton on the Poincaré return map gets unreliable for the period-1 / period-N case; the overlay and atlas presets handle that range via continuation from this stable seed.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 2.5),
            "bifurcationParam" => "c",
            "skeletonParam" => 2.5,
            "periods" => [1],
            "nInitial" => 6,
            "tol" => 1e-8,
            "maxIter" => 50,
            "fdStep" => 1e-6,
            "solver" => "tsit5",
            "searchMin" => [3.5, 0.8],
            "searchMax" => [6.0, 2.5]
        )
    )
end

function _rossler_phase_portrait_preset()
    Dict(
        "id" => "rossler-phase-canonical",
        "label" => "Phase portrait: canonical chaotic attractor",
        "description" => "Single-scroll Rössler attractor at the textbook (a, b, c) = (0.2, 0.2, 5.7), integrated long enough to settle onto the attractor; retains the last 30 Poincaré crossings.",
        "analysisType" => "phase_portrait",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
            "solver" => "tsit5",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 400.0,
            "phaseTailFraction" => 0.5,
            "phasePoincareCrossings" => 30,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-8,
            "abstol" => 1e-8
        )
    )
end

function _rossler_bif_map_preset()
    Dict(
        "id" => "rossler-map-c-a",
        "label" => "2D map: (c, a) at b=0.2",
        "description" => "Two-parameter periodicity map sweeping c against a with b = 0.2 fixed. The bottom of the panel (small a) is mostly periodic; the upper-right corner is the developed chaotic regime.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
            "mapAParam" => "c",
            "mapBParam" => "a",
            "mapAMin" => 2.0,
            "mapAMax" => 6.0,
            "mapASteps" => 60,
            "mapBMin" => 0.05,
            "mapBMax" => 0.4,
            "mapBSteps" => 60,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 200,
            "solver" => "tsit5"
        )
    )
end

function _rossler_presets()
    [
        _rossler_atlas_preset(),
        _rossler_continuation_preset(),
        _rossler_brute_force_preset(),
        _rossler_skeleton_preset(),
        _rossler_phase_portrait_preset(),
        _rossler_bif_map_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Memristive diode-bridge BPF chaotic circuit presets (Xu et al. 2017).
# Primary bifurcation parameter is a = R²C/L (tiny absolute scale, so ds /
# signatureParamTol are scaled down accordingly). Documented regimes at the
# typical (c, k) = (6.02e-6, 0.05) with IC (0, 0.01, 0): period-1 a≈0.014,
# period-2 a≈0.022, chaos (spiral) a≈0.028, period-3 window a≈0.031. The system
# is stiff near the origin so presets use the stiff-aware "auto" solver. The
# y = 0 (upward) Poincaré section maps the period-1 orbit to (x, z) ≈ (−4.0,
# 0.544).
# References: Xu, Zhang, Wang, Wu & Bao, Math. Probl. Eng. 2017:2461964,
# doi:10.1155/2017/2461964; Bao, Wang, Xu, Wu & Hu, IEEE TCAS-II 64(8):977
# (2017), doi:10.1109/TCSII.2017.2710953.
# ──────────────────────────────────────────────────────────────────────────────

function _mdb_default_run_config()
    Dict(
        "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
        "bifurcationParam" => "a",
        "paramMin" => 0.001,
        "paramMax" => 0.1,
        "periods" => [1, 2, 3],
        "skeletonParams" => [0.014, 0.022, 0.031],
        "skeletonParam" => 0.014,
        "highPeriodSplitAt" => 2,
        "highPeriodSkeletons" => [0.031],
        "bfSteps" => 160,
        "bfIterations" => 160,
        "bfTransient" => 110,
        "nInitial" => 8,
        "solver" => "auto",
        "ds" => 0.0003,
        "dsmax" => 0.001,
        "dsmin" => 1e-8,
        "maxSteps" => 500,
        "newtonTol" => 1e-8,
        "newtonMaxIter" => 30,
        "tol" => 1e-7,
        "maxIter" => 50,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => true,
        "signatureParamTol" => 2e-4,
        "signatureStateTol" => 0.3,
        # Section keeps (x, z); the attractor spans x ∈ [-7, 7], z ∈ [0, 1.8].
        "searchMin" => [-7.0, 0.0],
        "searchMax" => [7.0, 1.8]
    )
end

function _mdb_atlas_preset()
    base = _mdb_default_run_config()
    base["paramMin"] = 0.012
    base["paramMax"] = 0.033
    base["periods"] = [1, 2, 3]
    base["bfSteps"] = 28
    base["bfIterations"] = 150
    base["bfTransient"] = 110
    base["nInitial"] = 6
    base["ds"] = 0.0002
    base["dsmax"] = 0.0008
    base["maxSteps"] = 300
    base["maxBranchesPerPeriod"] = 1
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 22,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "mdb-atlas-period-windows",
        "label" => "Automatic atlas: period-1/2/3 windows",
        "description" => "Atlas over a ∈ [0.012, 0.033] at (c, k) = (6.02e-6, 0.05). Brute-force reconnaissance discovers the period-1 (a≈0.014), period-2 (a≈0.022) and period-3 (a≈0.031) windows of the route to chaos and seeds continuation on each. Uses the stiff-aware auto solver.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _mdb_continuation_preset()
    cfg = _mdb_default_run_config()
    cfg["paramMin"] = 0.011
    cfg["paramMax"] = 0.0145
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [0.014]
    cfg["skeletonParam"] = 0.014
    cfg["highPeriodSkeletons"] = Float64[]
    cfg["maxBranchesPerPeriod"] = 1
    Dict(
        "id" => "mdb-continuation-period1",
        "label" => "Continuation: period-1 limit cycle in a",
        "description" => "Pseudo-arclength continuation of the Poincaré period-1 fixed point across a ∈ [0.011, 0.0145] at (c, k) = (6.02e-6, 0.05), inside the stable period-1 window just below the first period-doubling.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _mdb_brute_force_preset()
    Dict(
        "id" => "mdb-bf-a-route",
        "label" => "Brute force: a route to chaos",
        "description" => "Poincaré-section brute-force diagram across a ∈ [0.001, 0.1] at (c, k) = (6.02e-6, 0.05), reproducing the Xu et al. (2017) Fig. 5 bifurcation diagram: period, period-doubling, chaos (a ∈ [0.025, 0.056]), the period-3 window near a ≈ 0.031, and the second bifurcation region beyond a ≈ 0.056.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "bifurcationParam" => "a",
            "paramMin" => 0.001,
            "paramMax" => 0.1,
            "bfSteps" => 200,
            "bfIterations" => 150,
            "bfTransient" => 110,
            "solver" => "auto"
        )
    )
end

function _mdb_skeleton_preset()
    Dict(
        "id" => "mdb-skeleton-period1",
        "label" => "Skeleton: period-1 limit cycle at a=0.014",
        "description" => "Newton-Raphson skeleton search at a = 0.014, where the Poincaré period-1 fixed point sits at (x, z) ≈ (−4.0, 0.544) and is reliably found from a coarse seed grid. Deeper into the cascade the period-1 orbit becomes unstable and Newton on the Poincaré return map gets unreliable; the atlas preset handles that range via continuation from this stable seed.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.014, "c" => 6.02e-6, "k" => 0.05),
            "bifurcationParam" => "a",
            "skeletonParam" => 0.014,
            "periods" => [1],
            "nInitial" => 8,
            "tol" => 1e-7,
            "maxIter" => 50,
            "fdStep" => 1e-6,
            "solver" => "auto",
            "searchMin" => [-7.0, 0.0],
            "searchMax" => [7.0, 1.8]
        )
    )
end

function _mdb_phase_portrait_preset()
    Dict(
        "id" => "mdb-phase-chaotic",
        "label" => "Phase portrait: spiral chaotic attractor (a=0.028)",
        "description" => "Spiral chaotic attractor at a = 0.028, (c, k) = (6.02e-6, 0.05), the single-scroll regime of Xu et al. Fig. 6(e). Integrated with the stiff-aware auto solver long enough to settle onto the attractor; retains the last 30 Poincaré (y = 0) crossings.",
        "analysisType" => "phase_portrait",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "solver" => "auto",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 2500.0,
            "phaseTailFraction" => 0.5,
            "phasePoincareCrossings" => 30,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-8,
            "abstol" => 1e-8
        )
    )
end

function _mdb_bif_map_preset()
    Dict(
        "id" => "mdb-map-a-k",
        "label" => "2D map: (a, k) periodicity",
        "description" => "Two-parameter periodicity map sweeping a = R²C/L against the BPF feedback ratio k = R_i/R_f at fixed c = 6.02e-6. Reveals how the period/chaos structure of the a-route shifts with the filter gain. Uses the stiff-aware auto solver.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "mapAParam" => "a",
            "mapBParam" => "k",
            "mapAMin" => 0.001,
            "mapAMax" => 0.08,
            "mapASteps" => 44,
            "mapBMin" => 0.02,
            "mapBMax" => 0.08,
            "mapBSteps" => 32,
            "mapMaxPeriod" => 6,
            "mapPrecision" => 1e-3,
            "mapIterations" => 90,
            "solver" => "auto"
        )
    )
end

function _mdb_neighbor_preview_preset()
    Dict(
        "id" => "mdb-map-a-k-neighbor-preview",
        "label" => "2D map preview: (a, k) neighbour continuation",
        "description" => "Traversal-dependent preview of the (a, k) periodicity map using neighbour-seeded accelerated continuation with deterministic 4×4 tiles. Validated on threaded smoke benchmarks as a much faster exploratory branch-following view than the fixed-seed map, but it should not be interpreted as identical to the fixed-initial-condition classification in multistable regions.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "mapAParam" => "a",
            "mapBParam" => "k",
            "mapAMin" => 0.001,
            "mapAMax" => 0.08,
            "mapASteps" => 44,
            "mapBMin" => 0.02,
            "mapBMax" => 0.08,
            "mapBSteps" => 32,
            "mapMaxPeriod" => 6,
            "mapPrecision" => 1e-3,
            "mapIterations" => 90,
            "mapSeedMode" => "neighbor_accelerated",
            "mapNeighborTransient" => 10,
            "mapNeighborTileSizeA" => 4,
            "mapNeighborTileSizeB" => 4,
            "mapGridCache" => false,
            "solver" => "auto"
        )
    )
end

function _mdb_basins_preset()
    Dict(
        "id" => "mdb-basins-multistable",
        "label" => "Basins: coexisting limit cycles (a=0.0155)",
        "description" => "Initial-condition basin map at a = 0.0155, (c, k) = (6.02e-6, 0.05), a multistable regime where period-1 and period-3 limit cycles coexist (Xu et al. Fig. 8). Grid over the (v_C1, v_C2) = (x, y) initial plane ∈ [-1.5, 1.5]² with i_L(0) = 0; each initial condition is integrated with the stiff-aware auto solver and classified by its Poincaré return-map period. The two colours are the two basins.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.0155, "c" => 6.02e-6, "k" => 0.05),
            "bifurcationParam" => "a",
            "basinsBifParam" => 0.0155,
            "basinsMaxPeriod" => 6,
            "basinsPrecision" => 1e-3,
            "bfIterations" => 120,
            "gridXMin" => -1.5,
            "gridXMax" => 1.5,
            "gridXSteps" => 50,
            "gridYMin" => -1.5,
            "gridYMax" => 1.5,
            "gridYSteps" => 50,
            "solver" => "auto"
        )
    )
end

function _mdb_presets()
    [
        _mdb_atlas_preset(),
        _mdb_continuation_preset(),
        _mdb_brute_force_preset(),
        _mdb_skeleton_preset(),
        _mdb_phase_portrait_preset(),
        _mdb_basins_preset(),
        _mdb_bif_map_preset(),
        _mdb_neighbor_preview_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Voltage-mode (regular-sampled) PWM buck converter presets
#
# Bifurcation parameter is the proportional loop gain. At the default circuit
# (E = 24 V, Vref = 11.3 V, R = 22 Ω, L = 20 mH, C = 47 µF, T = 400 µs, ramp
# [3.8, 8.2]) the regulated period-1 fixed point is stable for gain ≲ 1.46 with
# a *complex-conjugate* multiplier pair whose magnitude rises toward 1; at
# gain ≈ 1.46 it crosses the unit circle in a Neimark–Sacker (torus-birth)
# bifurcation, after which the dynamics are quasiperiodic with mode-locked
# windows (e.g. gain ≈ 1.8) and chaos. Because the multiplier sits close to the
# unit circle just below the bifurcation, the closed-loop transient is long
# (thousands of switching periods), so every preset uses a large transient.
#
# References: Deane–Hamill, IEEE PESC (1990), doi:10.1109/PESC.1990.131228;
# Yuan–Banerjee–Ott–Yorke, IEEE TCAS-I 45(7):707 (1998),
# doi:10.1109/81.703837; Banerjee & Verghese (eds.), "Nonlinear Phenomena in
# Power Electronics", IEEE Press (2001), ch. 5.
# ──────────────────────────────────────────────────────────────────────────────

function _buck_vm_default_run_config()
    Dict(
        "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
        "bifurcationParam" => "gain",
        "paramMin" => 1.0,
        "paramMax" => 2.4,
        "periods" => [1, 2, 3, 4, 5],
        "skeletonParams" => [1.1, 1.2, 1.3],
        "skeletonParam" => 1.2,
        "bfSteps" => 160,
        "bfIterations" => 4080,
        "bfTransient" => 4000,
        "nInitial" => 10,
        "solver" => "auto",
        "ds" => 0.01,
        "dsmax" => 0.04,
        "dsmin" => 1e-5,
        "maxSteps" => 400,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 35,
        "tol" => 1e-10,
        "maxIter" => 60,
        "fdStep" => 1e-7,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => false,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.2,
        "searchMin" => [5.0, 0.2],
        "searchMax" => [10.0, 0.4]
    )
end

function _buck_vm_atlas_preset()
    base = _buck_vm_default_run_config()
    base["paramMin"] = 1.0
    base["paramMax"] = 1.44
    base["periods"] = [1]
    base["bfSteps"] = 20
    base["bfIterations"] = 4040
    base["bfTransient"] = 4000
    base["maxBranchesPerPeriod"] = 1
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 16,
        "atlasReconPrecision" => 1e-4,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "buck_vm-atlas-period1-window",
        "label" => "Automatic atlas: regulated period-1 window",
        "description" => "Conservative atlas preset over the stable regulated window gain ∈ [1.0, 1.44], just below the Neimark–Sacker bifurcation. Uses a large brute-force transient (4000 periods) because convergence is slow near the bifurcation.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _buck_vm_continuation_preset()
    cfg = _buck_vm_default_run_config()
    cfg["paramMin"] = 1.0
    cfg["paramMax"] = 1.44
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [1.2]
    cfg["skeletonParam"] = 1.2
    cfg["maxBranchesPerPeriod"] = 1
    Dict(
        "id" => "buck_vm-continuation-period1",
        "label" => "Continuation: regulated period-1 branch in gain",
        "description" => "Pseudo-arclength continuation of the regulated period-1 fixed point across loop gain ∈ [1.0, 1.44], inside the stable window up to the Neimark–Sacker bifurcation near gain ≈ 1.46.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _buck_vm_brute_force_preset()
    Dict(
        "id" => "buck_vm-bf-neimark-sacker",
        "label" => "Brute force: gain sweep (Neimark–Sacker route)",
        "description" => "Direct brute-force diagram across loop gain ∈ [1.0, 2.4] at E = 24 V. Renders the regulated period-1 region, the Neimark–Sacker bifurcation near gain ≈ 1.46, and the quasiperiodic torus with mode-locked windows (e.g. near gain ≈ 1.8) beyond it. Uses a 4000-period transient because the closed-loop multiplier sits near the unit circle.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
            "bifurcationParam" => "gain",
            "paramMin" => 1.0,
            "paramMax" => 2.4,
            "bfSteps" => 220,
            "bfIterations" => 4120,
            "bfTransient" => 4000
        )
    )
end

function _buck_vm_skeleton_preset()
    Dict(
        "id" => "buck_vm-skeleton-period1",
        "label" => "Skeleton: regulated period-1 at gain=1.2",
        "description" => "Newton-Raphson skeleton search at gain = 1.2, E = 24, where the regulated period-1 fixed point near (v, i) ≈ (7.05, 0.27) is stable (complex multiplier |λ| ≈ 0.96) and reliably found from a coarse seed grid. Newton does not need the long transient that the iterate-and-settle analyses require.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
            "bifurcationParam" => "gain",
            "skeletonParam" => 1.2,
            "periods" => [1],
            "nInitial" => 8,
            "tol" => 1e-10,
            "maxIter" => 60,
            "searchMin" => [5.0, 0.2],
            "searchMax" => [10.0, 0.4]
        )
    )
end

function _buck_vm_basins_preset()
    Dict(
        "id" => "buck_vm-basins-multistable",
        "label" => "Basins: coexisting attractors (E=32, gain=1.45)",
        "description" => "Basin-of-attraction map at E = 32 V, gain = 1.45, a multistable regime where period-1 through period-6 attractors coexist (verified with a 4000-period settle). Initial-condition grid over (v, i) ∈ [4, 14] × [0.05, 0.55]; each point is iterated 4000 periods before its attractor period is classified.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 32.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.45),
            "bifurcationParam" => "gain",
            "basinsBifParam" => 1.45,
            "basinsMaxPeriod" => 8,
            "basinsPrecision" => 1e-4,
            "bfIterations" => 4000,
            "gridXMin" => 4.0,
            "gridXMax" => 14.0,
            "gridXSteps" => 80,
            "gridYMin" => 0.05,
            "gridYMax" => 0.55,
            "gridYSteps" => 80
        )
    )
end

function _buck_vm_bif_map_preset()
    Dict(
        "id" => "buck_vm-map-gain-E",
        "label" => "2D map: (gain, E) Neimark–Sacker boundary",
        "description" => "Two-parameter periodicity map sweeping loop gain against input voltage E at fixed R = 22 Ω, Vref = 11.3 V. The lower band (gain ≲ 1.46) is the regulated period-1 region; above it the Neimark–Sacker boundary gives way to quasiperiodic (period-0) and mode-locked behaviour. Uses 4000 iterations per grid point for settling.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
            "mapAParam" => "gain",
            "mapBParam" => "E",
            "mapAMin" => 1.0,
            "mapAMax" => 2.4,
            "mapASteps" => 56,
            "mapBMin" => 12.0,
            "mapBMax" => 36.0,
            "mapBSteps" => 56,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-4,
            "mapIterations" => 4000
        )
    )
end

function _buck_vm_presets()
    [
        _buck_vm_atlas_preset(),
        _buck_vm_continuation_preset(),
        _buck_vm_brute_force_preset(),
        _buck_vm_skeleton_preset(),
        _buck_vm_basins_preset(),
        _buck_vm_bif_map_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Peak-current-mode boost converter presets. The peak-current boost (Sc = 0) is
# a clean *monostable* period-doubling cascade — no coexisting attractors were
# found across (Iref, R, Sc), so basins is intentionally not offered. Period
# detection is relative-scaled (`_detect_period` divides by the orbit norm), so
# the wide voltage swing is fine; only the absolute branch-dedup tolerance
# `signatureStateTol` was bumped for scale.
# References: Tse & di Bernardo, Proc. IEEE 90(5):768 (2002),
# doi:10.1109/JPROC.2002.1015011; El Aroudi et al., IEEE TCAS-I 46(11):1374
# (1999), doi:10.1109/81.802837; Chan & Tse, IEEE TCAS-I 44(12):1129 (1997),
# doi:10.1109/81.645151.
# ──────────────────────────────────────────────────────────────────────────────

function _boost_default_run_config()
    Dict(
        "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
        "bifurcationParam" => "Iref",
        "paramMin" => 0.5,
        "paramMax" => 5.0,
        "periods" => [1, 2, 4],
        "skeletonParams" => [1.0, 1.2, 1.5],
        "skeletonParam" => 1.2,
        "bfSteps" => 240,
        "bfIterations" => 2400,
        "bfTransient" => 2000,
        "nInitial" => 10,
        "solver" => "auto",
        "ds" => 0.01,
        "dsmax" => 0.05,
        "dsmin" => 1e-5,
        "maxSteps" => 400,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 35,
        "tol" => 1e-10,
        "maxIter" => 60,
        "fdStep" => 1e-7,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => false,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.75,
        "searchMin" => [5.0, 0.2],
        "searchMax" => [30.0, 3.5]
    )
end

function _boost_atlas_preset()
    base = _boost_default_run_config()
    base["paramMin"] = 0.5
    base["paramMax"] = 2.6
    base["periods"] = [1, 2, 4]
    base["bfSteps"] = 40
    base["bfIterations"] = 2400
    base["bfTransient"] = 2000
    base["maxBranchesPerPeriod"] = 1
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 24,
        "atlasReconPrecision" => 1e-4,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "boost-atlas-pd-cascade",
        "label" => "Automatic atlas: period-doubling cascade in Iref",
        "description" => "Atlas over the peak-current reference Iref ∈ [0.5, 2.6] with slope compensation off (Sc = 0). Brute-force reconnaissance discovers the period-1, period-2 and period-4 windows of the current-mode subharmonic cascade and seeds continuation on each.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _boost_continuation_preset()
    cfg = _boost_default_run_config()
    cfg["paramMin"] = 0.5
    cfg["paramMax"] = 1.7
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [1.2]
    cfg["skeletonParam"] = 1.2
    cfg["maxBranchesPerPeriod"] = 1
    cfg["searchMin"] = [8.0, 0.3]
    cfg["searchMax"] = [22.0, 1.6]
    Dict(
        "id" => "boost-continuation-period1",
        "label" => "Continuation: regulated period-1 branch in Iref",
        "description" => "Pseudo-arclength continuation of the period-1 (one-pulse-per-clock) fixed point across Iref ∈ [0.5, 1.7], the stable current-mode window up to the first period-doubling near Iref ≈ 1.75 (duty ratio crossing 1/2).",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _boost_brute_force_preset()
    Dict(
        "id" => "boost-bf-pd-cascade",
        "label" => "Brute force: Iref sweep (period-doubling cascade)",
        "description" => "Direct brute-force diagram across the peak-current reference Iref ∈ [0.5, 5.0] at E = 10 V, R = 20 Ω, no slope compensation. Renders the period-1 region, the period-doubling cascade (period-2 near Iref ≈ 1.75, period-4 near Iref ≈ 2.4), the chaotic band beyond Iref ≈ 2.7, and the period-3 window near Iref ≈ 4.8.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
            "bifurcationParam" => "Iref",
            "paramMin" => 0.5,
            "paramMax" => 5.0,
            "bfSteps" => 240,
            "bfIterations" => 2400,
            "bfTransient" => 2000
        )
    )
end

function _boost_skeleton_preset()
    Dict(
        "id" => "boost-skeleton-period1",
        "label" => "Skeleton: period-1 fixed point at Iref=1.2",
        "description" => "Newton-Raphson skeleton search at Iref = 1.2 (E = 10, R = 20, Sc = 0), where the period-1 fixed point near (V, I) ≈ (15.3, 0.89) is stable and reliably found from a coarse seed grid. Newton needs no transient, unlike the iterate-and-settle analyses.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
            "bifurcationParam" => "Iref",
            "skeletonParam" => 1.2,
            "periods" => [1],
            "nInitial" => 8,
            "tol" => 1e-10,
            "maxIter" => 60,
            "searchMin" => [8.0, 0.3],
            "searchMax" => [22.0, 1.6]
        )
    )
end

function _boost_bif_map_preset()
    Dict(
        "id" => "boost-map-iref-sc",
        "label" => "2D map: (Iref, Sc) slope-compensation stabilisation",
        "description" => "Two-parameter periodicity map sweeping the peak-current reference Iref against the slope-compensation rate Sc at fixed E = 10 V, R = 20 Ω. At Sc = 0 the Iref axis shows the full period-1 → 2 → 4 → chaos cascade; increasing Sc widens the period-1 region, the textbook stabilisation of the current-mode subharmonic instability. Uses 2000 iterations per grid point for settling.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
            "mapAParam" => "Iref",
            "mapBParam" => "Sc",
            "mapAMin" => 0.5,
            "mapAMax" => 4.5,
            "mapASteps" => 56,
            "mapBMin" => 0.0,
            "mapBMax" => 4000.0,
            "mapBSteps" => 56,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-4,
            "mapIterations" => 2000
        )
    )
end

function _boost_presets()
    [
        _boost_atlas_preset(),
        _boost_continuation_preset(),
        _boost_brute_force_preset(),
        _boost_skeleton_preset(),
        _boost_bif_map_preset()
    ]
end

function _workbench_builtin_system_specs()
    threaded_default = Threads.nthreads() > 1
    specs = [
        Dict(
            "id" => "henon",
            "label" => "Hénon map",
            "kind" => "discrete",
            "description" => "Classic two-dimensional dissipative quadratic map.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"],
            "constructorOptions" => Dict{String, Any}[],
            "parameterDocs" => Dict(
                "a" => "Primary nonlinearity parameter; increasing it drives the period-doubling cascade.",
                "b" => "Dissipation parameter; controls contraction in the second coordinate. Swept against a in the two-parameter periodicity map."
            ),
            "analysisPresets" => _henon_presets(),
            "analysisDefaults" => Dict(
                "analysisParams" => Dict("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.0,
                "paramMax" => 1.4,
                "periods" => [1, 2, 3, 4],
                "skeletonParams" => [0.6, 1.0, 1.2],
                "bfSteps" => 160,
                "bfIterations" => 260,
                "bfTransient" => 200,
                "nInitial" => 10,
                "solver" => "auto",
                "ds" => 0.01,
                "dsmax" => 0.05,
                "dsmin" => 1e-6,
                "maxSteps" => 800,
                "newtonTol" => 1e-10,
                "newtonMaxIter" => 30,
                "tol" => 1e-10,
                "maxIter" => 50,
                "fdStep" => 1e-6,
                "maxBranchesPerPeriod" => 4,
                "threaded" => threaded_default,
                "reuseNeighborSeeds" => false,
                "signatureParamTol" => 1e-2,
                "signatureStateTol" => 0.4,
                "searchMin" => [-2.0, -1.0],
                "searchMax" => [2.0, 1.0],
                "skeletonParam" => 1.2,
                "basinsBifParam" => 1.0,
                "basinsMaxPeriod" => 8,
                "basinsPrecision" => 1e-4,
                "gridXMin" => -2.0,
                "gridXMax" => 2.0,
                "gridXSteps" => 40,
                "gridYMin" => -1.0,
                "gridYMax" => 1.0,
                "gridYSteps" => 40,
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.0,
                "mapAMax" => 1.4,
                "mapASteps" => 60,
                "mapBMin" => 0.0,
                "mapBMax" => 0.35,
                "mapBSteps" => 60,
                "mapMaxPeriod" => 8,
                "mapPrecision" => 1e-3,
                "mapIterations" => 240
            )
        ),
        Dict(
            "id" => "buck",
            "label" => "Buck converter",
            "kind" => "discrete",
            "description" => "Piecewise-smooth switching map for a DC-DC buck converter.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"],
            "constructorOptions" => Dict{String, Any}[],
            "parameterDocs" => Dict(
                "Iref" => "Reference current threshold that drives the switching event.",
                "Ein" => "Input voltage parameter for the converter."
            ),
            "analysisPresets" => _buck_presets(),
            "analysisDefaults" => Dict(
                "analysisParams" => Dict("Iref" => 0.8, "Ein" => 10.0),
                "bifurcationParam" => "Iref",
                "paramMin" => 0.2,
                "paramMax" => 1.2,
                "periods" => [1, 2, 3],
                "skeletonParams" => [0.6, 0.8, 1.0],
                "bfSteps" => 120,
                "bfIterations" => 240,
                "bfTransient" => 180,
                "nInitial" => 8,
                "solver" => "auto",
                "ds" => 0.005,
                "dsmax" => 0.02,
                "dsmin" => 1e-6,
                "maxSteps" => 700,
                "newtonTol" => 1e-10,
                "newtonMaxIter" => 35,
                "tol" => 1e-9,
                "maxIter" => 60,
                "fdStep" => 1e-6,
                "maxBranchesPerPeriod" => 3,
                "threaded" => threaded_default,
                "reuseNeighborSeeds" => false,
                "signatureParamTol" => 5e-3,
                "signatureStateTol" => 0.2,
                "searchMin" => [0.0, 0.0],
                "searchMax" => [20.0, 5.0],
                "skeletonParam" => 0.8,
                "basinsBifParam" => 0.8,
                "basinsMaxPeriod" => 6,
                "basinsPrecision" => 1e-4,
                "gridXMin" => 0.0,
                "gridXMax" => 20.0,
                "gridXSteps" => 30,
                "gridYMin" => 0.0,
                "gridYMax" => 3.0,
                "gridYSteps" => 30,
                "mapAParam" => "Iref",
                "mapBParam" => "Ein",
                "mapAMin" => 0.3,
                "mapAMax" => 1.2,
                "mapASteps" => 30,
                "mapBMin" => 8.0,
                "mapBMax" => 16.0,
                "mapBSteps" => 24,
                "mapMaxPeriod" => 8,
                "mapPrecision" => 1e-4,
                "mapIterations" => 260
            )
        ),
        Dict(
            "id" => "buck_voltage_mode",
            "label" => "Buck converter (voltage-mode)",
            "kind" => "discrete",
            "description" => "Regular-sampled voltage-mode PWM buck converter; closed-form 2D map (Deane–Hamill 1990 circuit, Yuan–Banerjee–Ott–Yorke 1998). The default presets sweep loop gain and show a Neimark–Sacker bifurcation (torus birth) near gain ≈ 1.46; the duty-clamp can also produce border-collision events at parameters where the duty saturates.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "L", "label" => "L", "type" => "float", "default" => 20e-3, "min" => 1e-3, "max" => 100e-3, "step" => 1e-3, "description" => "Output filter inductance. Default 20 mH (Deane–Hamill)."),
                Dict("name" => "C", "label" => "C", "type" => "float", "default" => 47e-6, "min" => 1e-6, "max" => 500e-6, "step" => 1e-6, "description" => "Output filter capacitance. Default 47 µF (Deane–Hamill)."),
                Dict("name" => "T", "label" => "T", "type" => "float", "default" => 400e-6, "min" => 50e-6, "max" => 2e-3, "step" => 10e-6, "description" => "Switching period. Default 400 µs (2.5 kHz clock)."),
                Dict("name" => "VL", "label" => "VL", "type" => "float", "default" => 3.8, "min" => 0.0, "max" => 10.0, "step" => 0.1, "description" => "Lower bound of the PWM sawtooth ramp."),
                Dict("name" => "VU", "label" => "VU", "type" => "float", "default" => 8.2, "min" => 1.0, "max" => 15.0, "step" => 0.1, "description" => "Upper bound of the PWM sawtooth ramp.")
            ],
            "parameterDocs" => Dict(
                "E" => "Input (supply) voltage. Held fixed (24 V) in the default gain sweep; it sets the operating point and the input level for the (gain, E) 2D map.",
                "Vref" => "Reference voltage the controller regulates the output toward.",
                "R" => "Load resistance across the output capacitor.",
                "gain" => "Proportional loop gain of the voltage-mode controller and the primary bifurcation parameter. The regulated period-1 orbit is stable for gain ≲ 1.46 (complex-conjugate multiplier pair) and loses stability in a Neimark–Sacker bifurcation there, giving a quasiperiodic torus with mode-locked windows and chaos beyond."
            ),
            "analysisPresets" => _buck_vm_presets(),
            "analysisDefaults" => merge(
                _buck_vm_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "basinsBifParam" => 1.45,
                    "basinsMaxPeriod" => 8,
                    "basinsPrecision" => 1e-4,
                    "gridXMin" => 4.0,
                    "gridXMax" => 14.0,
                    "gridXSteps" => 60,
                    "gridYMin" => 0.05,
                    "gridYMax" => 0.55,
                    "gridYSteps" => 60,
                    "mapAParam" => "gain",
                    "mapBParam" => "E",
                    "mapAMin" => 1.0,
                    "mapAMax" => 2.4,
                    "mapASteps" => 56,
                    "mapBMin" => 12.0,
                    "mapBMax" => 36.0,
                    "mapBSteps" => 56,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-4,
                    "mapIterations" => 4000
                )
            )
        ),
        Dict(
            "id" => "boost_converter",
            "label" => "Boost converter (peak-current)",
            "kind" => "discrete",
            "description" => "Peak-current-mode PWM boost converter; closed-form 2D map (decoupled ON ramp + coupled LC OFF stage). Sweeping the peak-current reference Iref shows the classic current-mode subharmonic period-doubling cascade to chaos (period-2 near Iref ≈ 1.75, chaos beyond Iref ≈ 2.7) with a period-3 window near Iref ≈ 4.8. The cascade is monostable, so basins is not offered; slope compensation (Sc) stabilises it.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "L", "label" => "L", "type" => "float", "default" => 1e-3, "min" => 1e-4, "max" => 10e-3, "step" => 1e-4, "description" => "Inductance. Default 1 mH."),
                Dict("name" => "C", "label" => "C", "type" => "float", "default" => 12e-6, "min" => 1e-6, "max" => 200e-6, "step" => 1e-6, "description" => "Output filter capacitance. Default 12 µF."),
                Dict("name" => "T", "label" => "T", "type" => "float", "default" => 100e-6, "min" => 10e-6, "max" => 1e-3, "step" => 5e-6, "description" => "Switching period. Default 100 µs (10 kHz clock).")
            ],
            "parameterDocs" => Dict(
                "Iref" => "Peak-current reference and primary bifurcation parameter. The switch turns off when the inductor current reaches Iref. The period-1 orbit is stable for Iref ≲ 1.75 A (duty ratio below 1/2); above it the current-mode subharmonic instability drives a period-doubling cascade to chaos.",
                "E" => "Input (supply) voltage. Held fixed (10 V) in the default Iref sweep; sets the inductor charging slope E/L and the operating point.",
                "R" => "Load resistance across the output capacitor; sets the output voltage level and the OFF-stage damping.",
                "Sc" => "Slope-compensation rate (A/s) subtracted from the reference during the ON stage. Sc = 0 is uncompensated (cascade present); raising Sc widens the stable period-1 region and is the standard cure for the subharmonic instability."
            ),
            "analysisPresets" => _boost_presets(),
            "analysisDefaults" => merge(
                _boost_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "Iref",
                    "mapBParam" => "Sc",
                    "mapAMin" => 0.5,
                    "mapAMax" => 4.5,
                    "mapASteps" => 56,
                    "mapBMin" => 0.0,
                    "mapBMax" => 4000.0,
                    "mapBSteps" => 56,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-4,
                    "mapIterations" => 2000
                )
            )
        ),
        Dict(
            "id" => "vilnius",
            "label" => "Vilnius oscillator",
            "kind" => "continuous",
            "description" => "Three-parameter Vilnius oscillator from the paper.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "b", "label" => "b", "type" => "float", "default" => 30.0, "min" => 5.0, "max" => 80.0, "step" => 0.5, "description" => "Slow subsystem forcing / bias parameter in the Vilnius oscillator."),
                Dict("name" => "ε", "label" => "ε", "type" => "float", "default" => 0.2, "min" => 0.01, "max" => 0.5, "step" => 0.01, "description" => "Timescale-separation parameter in ε·dz/dt = ... ; smaller values stiffen the dynamics.")
            ],
            "parameterDocs" => Dict(
                "a" => "Linear feedback / damping parameter swept for the paper bifurcation figures.",
                "b" => "Bias term driving the z-subsystem.",
                "ε" => "Small parameter controlling the stiffness / timescale separation of the z dynamics."
            ),
            "analysisPresets" => _vilnius_presets(),
            "analysisDefaults" => Dict(
                "bifurcationParam" => "a",
                "analysisParams" => Dict("a" => 0.2, "b" => 30.0, "ε" => 0.2),
                "paramMin" => 0.05,
                "paramMax" => 0.6,
                "periods" => [1, 2, 3, 4],
                "skeletonParams" => [0.10, 0.22, 0.38, 0.48],
                "highPeriodSplitAt" => 2,
                "highPeriodSkeletons" => [0.48],
                "bfSteps" => 180,
                "bfIterations" => 360,
                "bfTransient" => 300,
                "nInitial" => 6,
                "solver" => "auto",
                "ds" => 0.002,
                "dsmax" => 0.008,
                "dsmin" => 1e-7,
                "maxSteps" => 900,
                "newtonTol" => 1e-8,
                "newtonMaxIter" => 30,
                "tol" => 1e-6,
                "maxIter" => 30,
                "fdStep" => 1e-6,
                "maxBranchesPerPeriod" => 4,
                "threaded" => threaded_default,
                "reuseNeighborSeeds" => true,
                "signatureParamTol" => 1e-2,
                "signatureStateTol" => 0.75,
                "searchMin" => [-70.0, 15.0],
                "searchMax" => [-20.0, 30.0],
                "skeletonParam" => 0.48,
                "phaseTimeStart" => 0.0,
                "phaseTimeStop" => 600.0,
                "phaseTailFraction" => 0.5,
                "phasePoincareCrossings" => 30,
                "phaseMaxSavedPoints" => 0,
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.05,
                "mapAMax" => 0.6,
                "mapASteps" => 50,
                "mapBMin" => 20.0,
                "mapBMax" => 40.0,
                "mapBSteps" => 40,
                "mapMaxPeriod" => 8,
                "mapPrecision" => 1e-3,
                "mapIterations" => 200
            )
        ),
        Dict(
            "id" => "colpitts_simple",
            "label" => "Colpitts oscillator (simple)",
            "kind" => "continuous",
            "description" => "Piecewise-linear Colpitts oscillator from the analogue-chaos article, with the MATLAB Poincaré section at I_L = 0.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => _colpitts_constructor_options(simple=true),
            "parameterDocs" => _colpitts_parameter_docs(),
            "analysisPresets" => vcat(_colpitts_article_presets("colpitts_simple"), [_colpitts_simple_atlas_preset()]),
            "analysisDefaults" => merge(
                _colpitts_simple_beta_continuation_run_config(),
                Dict(
                "threaded" => threaded_default,
                "mapAParam" => "C1",
                "mapBParam" => "C2",
                "mapAMin" => 30e-9,
                "mapAMax" => 60e-9,
                "mapASteps" => 100,
                "mapBMin" => 30e-9,
                "mapBMax" => 60e-9,
                "mapBSteps" => 100,
                "mapMaxPeriod" => 10,
                "mapPrecision" => 1e-3,
                "mapIterations" => 180
            ))
        ),
        Dict(
            "id" => "colpitts_exponential",
            "label" => "Colpitts oscillator (exponential)",
            "kind" => "continuous",
            "description" => "Exponential-transistor Colpitts oscillator from the article, using the MATLAB-style I_L = 0 Poincaré section.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => _colpitts_constructor_options(),
            "parameterDocs" => _colpitts_parameter_docs(),
            "analysisPresets" => vcat(_colpitts_article_presets("colpitts_exponential"), [_colpitts_exponential_atlas_preset()]),
            "analysisDefaults" => merge(
                _colpitts_voltage_cascade_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "C1",
                    "mapBParam" => "C2",
                    "mapAMin" => 30e-9,
                    "mapAMax" => 60e-9,
                    "mapASteps" => 100,
                    "mapBMin" => 30e-9,
                    "mapBMax" => 60e-9,
                    "mapBSteps" => 100,
                    "mapMaxPeriod" => 10,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 180
                )
            )
        ),
        Dict(
            "id" => "colpitts_dynamic_beta",
            "label" => "Colpitts oscillator (dynamic β)",
            "kind" => "continuous",
            "description" => "Exponential Colpitts model with current-dependent β, following the article's fitted 2N3904 gain curve.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => _colpitts_constructor_options(dynamic_beta=true),
            "parameterDocs" => _colpitts_parameter_docs(dynamic_beta=true),
            "analysisPresets" => vcat(_colpitts_article_presets("colpitts_dynamic_beta"; dynamic_beta=true), [_colpitts_dynamic_beta_atlas_preset()]),
            "analysisDefaults" => merge(
                _colpitts_voltage_cascade_run_config(dynamic_beta=true),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "C1",
                    "mapBParam" => "C2",
                    "mapAMin" => 30e-9,
                    "mapAMax" => 60e-9,
                    "mapASteps" => 100,
                    "mapBMin" => 30e-9,
                    "mapBMax" => 60e-9,
                    "mapBSteps" => 100,
                    "mapMaxPeriod" => 10,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 180
                )
            )
        ),
        Dict(
            "id" => "ikeda",
            "label" => "Ikeda map",
            "kind" => "discrete",
            "description" => "Two-dimensional discrete map for the field amplitude in an optical ring cavity (Hammel–Jones–Moloney 1985).",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "a", "label" => "a", "type" => "float", "default" => 0.4, "min" => 0.0, "max" => 1.5, "step" => 0.01, "description" => "Phase-law offset constant; overridden by the swept `a` value when it is bifurcated. Default 0.4 matches the canonical 1985 form."),
                Dict("name" => "b", "label" => "b", "type" => "float", "default" => 6.0, "min" => 1.0, "max" => 12.0, "step" => 0.1, "description" => "Phase-law denominator strength controlling the nonlinearity. Default 6.0 matches the canonical 1985 form.")
            ],
            "parameterDocs" => Dict(
                "u" => "Loss / feedback magnitude. Primary bifurcation parameter: u ≈ 0.5 is the stable fixed point, the period-doubling cascade opens around u ≈ 0.7, and u ≈ 0.85–0.9 is the chaotic regime.",
                "a" => "Constant phase offset in t_n = a − b/(1 + x² + y²). Held at 0.4 in the standard parameterization.",
                "b" => "Phase-denominator coefficient in t_n = a − b/(1 + x² + y²). Held at 6.0 in the standard parameterization."
            ),
            "analysisPresets" => _ikeda_presets(),
            "analysisDefaults" => merge(
                _ikeda_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "basinsBifParam" => 0.85,
                    "basinsMaxPeriod" => 8,
                    "basinsPrecision" => 1e-4,
                    "gridXMin" => -1.0,
                    "gridXMax" => 2.0,
                    "gridXSteps" => 60,
                    "gridYMin" => -2.5,
                    "gridYMax" => 1.0,
                    "gridYSteps" => 60,
                    "mapAParam" => "u",
                    "mapBParam" => "b",
                    "mapAMin" => 0.4,
                    "mapAMax" => 0.95,
                    "mapASteps" => 60,
                    "mapBMin" => 4.0,
                    "mapBMax" => 8.0,
                    "mapBSteps" => 60,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 220
                )
            )
        ),
        Dict(
            "id" => "rossler",
            "label" => "Rössler oscillator",
            "kind" => "continuous",
            "description" => "Canonical three-dimensional chaotic ODE with a single quadratic nonlinearity (Rössler 1976).",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "a", "label" => "a", "type" => "float", "default" => 0.2, "min" => 0.0, "max" => 0.5, "step" => 0.005, "description" => "Linear feedback coefficient in dy/dt = x + a·y. Standard value 0.2."),
                Dict("name" => "b", "label" => "b", "type" => "float", "default" => 0.2, "min" => 0.0, "max" => 2.0, "step" => 0.01, "description" => "Constant injection in dz/dt = b + z(x − c). Standard value 0.2."),
                Dict("name" => "c", "label" => "c", "type" => "float", "default" => 5.7, "min" => 1.5, "max" => 12.0, "step" => 0.05, "description" => "Sweep parameter in dz/dt = b + z(x − c). Canonical chaotic value 5.7 (Rössler 1976).")
            ],
            "parameterDocs" => Dict(
                "a" => "Linear feedback coefficient. Period-doubling onset and chaos shift with a; held at 0.2 in textbook sweeps.",
                "b" => "Constant injection into the z subsystem. Held at 0.2 in textbook sweeps.",
                "c" => "Primary bifurcation parameter for the standard cascade: c ≈ 2.5 period-1, 3.5 period-2, 4.0 period-4, 4.23 chaos onset, 4.6 period-3 window, 5.7 fully developed chaos."
            ),
            "analysisPresets" => _rossler_presets(),
            "analysisDefaults" => merge(
                _rossler_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "c",
                    "mapBParam" => "a",
                    "mapAMin" => 2.0,
                    "mapAMax" => 6.0,
                    "mapASteps" => 60,
                    "mapBMin" => 0.05,
                    "mapBMax" => 0.4,
                    "mapBSteps" => 60,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 200
                )
            )
        ),
        Dict(
            "id" => "memristive_diode_bridge",
            "label" => "Memristive diode bridge (BPF)",
            "kind" => "continuous",
            "description" => "Third-order memristive diode-bridge band-pass-filter chaotic circuit (Xu et al. 2017). Sweeping a = R²C/L from 0.001 to 0.1 gives period, period-doubling, chaos, and a period-3 window near a ≈ 0.031, with coexisting (multistable) attractors under different initial conditions — the basins preset maps them. Stiff near the origin (uses the auto solver).",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "basins", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "c", "label" => "c", "type" => "float", "default" => 6.02e-6, "min" => 1e-7, "max" => 1e-4, "step" => 1e-7, "description" => "Diode-bridge scale c = 2ρRI_S. Tiny (≈6e-6) and held fixed; barely affects the in-plane dynamics."),
                Dict("name" => "k", "label" => "k", "type" => "float", "default" => 0.05, "min" => 0.0, "max" => 0.2, "step" => 0.005, "description" => "BPF feedback ratio k = R_i/R_f. Standard value 0.05.")
            ],
            "parameterDocs" => Dict(
                "a" => "Primary bifurcation parameter a = R²C/L (varied via the capacitors in hardware). a ≈ 0.014 period-1, 0.022 period-2, 0.028 chaos (spiral), 0.031 period-3 window; chaos fills 0.025 < a < 0.056.",
                "c" => "Diode-bridge scale c = 2ρRI_S ≈ 6.02e-6. Held fixed; the eigenvalues at the origin are essentially independent of it.",
                "k" => "Band-pass-filter feedback ratio k = R_i/R_f (≈ 0.05). Secondary parameter for the 2D (a, k) map."
            ),
            "analysisPresets" => _mdb_presets(),
            "analysisDefaults" => merge(
                _mdb_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "basinsBifParam" => 0.0155,
                    "basinsMaxPeriod" => 6,
                    "basinsPrecision" => 1e-3,
                    "gridXMin" => -1.5,
                    "gridXMax" => 1.5,
                    "gridXSteps" => 50,
                    "gridYMin" => -1.5,
                    "gridYMax" => 1.5,
                    "gridYSteps" => 50,
                    "mapAParam" => "a",
                    "mapBParam" => "k",
                    "mapAMin" => 0.001,
                    "mapAMax" => 0.08,
                    "mapASteps" => 44,
                    "mapBMin" => 0.02,
                    "mapBMax" => 0.08,
                    "mapBSteps" => 32,
                    "mapMaxPeriod" => 6,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 90
                )
            )
        )
    ]
    return _apply_workbench_extended_analysis_support!(specs)
end

function _workbench_imported_specs()
    lock(_WORKBENCH_LOCK) do
        return collect(values(_WORKBENCH_IMPORTED_SPECS))
    end
end

"""Built-in and imported systems available in the workbench."""
function _workbench_system_specs()
    vcat(_workbench_builtin_system_specs(), _workbench_imported_specs())
end

_workbench_system_spec(key::AbstractString) = begin
    for spec in _workbench_system_specs()
        spec["id"] == key && return spec
    end
    error("Unknown workbench system '$key'.")
end


_json_safe(value::Nothing) = nothing
_json_safe(value::AbstractDict) = Dict{String, Any}(String(k) => _json_safe(v) for (k, v) in pairs(value))
_json_safe(value::NamedTuple) = Dict{String, Any}(String(k) => _json_safe(v) for (k, v) in pairs(value))
_json_safe(value::AbstractMatrix) = [_json_safe(collect(row)) for row in eachrow(value)]
_json_safe(value::AbstractVector) = [_json_safe(v) for v in value]
_json_safe(value::Tuple) = [_json_safe(v) for v in value]
_json_safe(value::Real) = isfinite(value) ? value : nothing
_json_safe(value) = _plain(value)

"""
Serialise `value` into canonical JSON with sorted dict keys, used for cache-key
fingerprinting. Output is bytewise stable across calls so the resulting SHA-1
is reproducible. Streams into an `IOBuffer` to avoid the intermediate-string
allocations that the previous recursive `join` / interpolation version paid at
every nesting level (atlas run-config dicts can be 20–50 kB serialised).
"""
function _stable_repr_into(io::IO, value::Nothing)
    write(io, "null")
end
_stable_repr_into(io::IO, value::Bool) = write(io, value ? "true" : "false")
_stable_repr_into(io::IO, value::AbstractString) = JSON3.write(io, String(value))
_stable_repr_into(io::IO, value::Symbol) = JSON3.write(io, String(value))
_stable_repr_into(io::IO, value::Real) = JSON3.write(io, value)
function _stable_repr_into(io::IO, value::AbstractVector)
    write(io, '[')
    first = true
    for v in value
        first ? (first = false) : write(io, ',')
        _stable_repr_into(io, v)
    end
    write(io, ']')
end
function _stable_repr_into(io::IO, value::AbstractDict)
    keys_sorted = sort!(collect(keys(value)); by=x -> String(x))
    write(io, '{')
    first = true
    for key in keys_sorted
        first ? (first = false) : write(io, ',')
        JSON3.write(io, String(key))
        write(io, ':')
        _stable_repr_into(io, value[key])
    end
    write(io, '}')
end
_stable_repr_into(io::IO, value) = JSON3.write(io, _plain(value))

function _stable_repr(value)
    io = IOBuffer()
    _stable_repr_into(io, value)
    return String(take!(io))
end

function _workbench_file_fingerprint(path::AbstractString)
    isempty(path) && return Dict{String, Any}()
    if !isfile(path)
        return Dict("filePath" => String(path), "exists" => false)
    end
    st = stat(path)
    return Dict(
        "filePath" => String(path),
        "exists" => true,
        "size" => st.size,
        "mtime" => Dates.format(Dates.unix2datetime(st.mtime), dateformat"yyyy-mm-ddTHH:MM:SS.s")
    )
end

function _workbench_import_fingerprint(source::AbstractDict{<:AbstractString, <:Any})
    isempty(source) && return Dict{String, Any}()
    file_path = _as_string(get(source, "filePath", ""), "")
    manifest_path = _as_string(get(source, "manifestPath", ""), "")
    return Dict(
        "id" => _as_string(get(source, "id", ""), ""),
        "constructorName" => _as_string(get(source, "constructorName", ""), ""),
        "constructorKwargs" => _plain(get(source, "constructorKwargs", Dict{String, Any}())),
        "file" => _workbench_file_fingerprint(file_path),
        "manifest" => _workbench_file_fingerprint(manifest_path)
    )
end

function _default_imported_spec_id(seed::AbstractString)
    payload = Vector{UInt8}(codeunits(normpath(abspath(String(seed)))))
    return "imported:" * bytes2hex(sha1(payload))[1:16]
end

function _normalize_imported_spec_id(value, seed::AbstractString)
    explicit = strip(_as_string(value, ""))
    isempty(explicit) && return _default_imported_spec_id(seed)
    return startswith(explicit, "imported:") ? explicit : "imported:" * explicit
end

function _normalize_analysis_presets(value)
    value isa AbstractVector || return Dict{String, Any}[]
    return Dict{String, Any}[
        Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(item))
        for item in value if item isa AbstractDict
    ]
end

_is_workbench_model_manifest_name(path::AbstractString) = begin
    name = lowercase(basename(String(path)))
    return name == "model.json" || endswith(name, ".model.json")
end

function _workbench_catalog_relative_depth(root::AbstractString, dir::AbstractString)
    rel = relpath(String(dir), String(root))
    rel == "." && return 0
    return length(split(rel, r"[\\/]+"))
end

function _skip_workbench_model_catalog_dir(name::AbstractString)
    base = basename(String(name))
    return startswith(base, ".") || base in ("node_modules", "__pycache__", ".venv", "venv", "dist", "build", "target")
end

const _WORKBENCH_MODEL_CATALOG_MAX_DEPTH = 12
const _WORKBENCH_MODEL_CATALOG_MAX_MANIFESTS = 256

function _workbench_model_manifest_paths(root::AbstractString)
    root_dir = normpath(abspath(String(root)))
    isdir(root_dir) || error("Custom model catalog directory not found: $(root_dir)")
    manifests = String[]
    for (dir, dirs, files) in walkdir(root_dir; topdown=true)
        depth = _workbench_catalog_relative_depth(root_dir, dir)
        if depth >= _WORKBENCH_MODEL_CATALOG_MAX_DEPTH
            empty!(dirs)
        else
            filter!(dir -> !_skip_workbench_model_catalog_dir(dir), dirs)
        end
        for file in files
            _is_workbench_model_manifest_name(file) || continue
            push!(manifests, normpath(joinpath(dir, file)))
            length(manifests) <= _WORKBENCH_MODEL_CATALOG_MAX_MANIFESTS || error(
                "Custom model catalog $(root_dir) contains more than $(_WORKBENCH_MODEL_CATALOG_MAX_MANIFESTS) manifests. Narrow the import directory or remove unrelated model.json files."
            )
        end
    end
    sort!(manifests)
    return manifests
end

function _load_workbench_model_manifest(path::AbstractString)
    manifest_path = normpath(abspath(String(path)))
    isfile(manifest_path) || error("Custom model manifest not found: $(manifest_path)")
    raw = _plain(JSON3.read(read(manifest_path, String)))
    raw isa AbstractDict || error("Custom model manifest must be a JSON object: $(manifest_path)")
    return Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(raw))
end

function _manifest_import_source(manifest_path::AbstractString, manifest::AbstractDict{<:AbstractString, <:Any};
                                 id_override::Union{Nothing, AbstractString}=nothing)
    manifest_abs = normpath(abspath(String(manifest_path)))
    file_rel = _as_string(get(manifest, "sourceFile", get(manifest, "filePath", "")), "")
    isempty(file_rel) && error("Custom model manifest $(manifest_abs) must define 'sourceFile'.")
    constructor_name = _as_string(get(manifest, "constructorName", ""), "")
    isempty(constructor_name) && error("Custom model manifest $(manifest_abs) must define 'constructorName'.")
    file_path = isabspath(file_rel) ? normpath(file_rel) : normpath(joinpath(dirname(manifest_abs), file_rel))
    isfile(file_path) || error("Custom model source file not found: $(file_path)")
    seed = isnothing(id_override) ? manifest_abs : String(id_override)
    source = Dict{String, Any}(
        "id" => isnothing(id_override) ? _normalize_imported_spec_id(get(manifest, "id", ""), seed) : String(id_override),
        "manifestPath" => manifest_abs,
        "filePath" => file_path,
        "constructorName" => constructor_name,
        "label" => _as_string(get(manifest, "label", constructor_name), constructor_name),
        "description" => _as_string(get(manifest, "description", "Imported custom model."), "Imported custom model."),
        "constructorKwargs" => _jsonish_dict(get(manifest, "constructorKwargs", Dict{String, Any}())),
        "parameterDocs" => _jsonish_dict(get(manifest, "parameterDocs", Dict{String, Any}())),
        "analysisDefaults" => _jsonish_dict(get(manifest, "analysisDefaults", Dict{String, Any}())),
        "supportedAnalyses" => String[_as_string(item, "") for item in get(manifest, "supportedAnalyses", Any[]) if !isempty(strip(_as_string(item, "")))],
        "analysisPresets" => _normalize_analysis_presets(get(manifest, "analysisPresets", Any[]))
    )
    return source
end

"""
Best-effort version string for a loaded module. Returns "unknown" when `pkgversion`
either resolves to `nothing` (module not tracked as a registered package) or throws
(some harnesses can produce a module without a fully resolvable Pkg origin). The
point is to fingerprint the *runtime*, not to be authoritative — failure here must
not break cache-key generation. `Base.pkgversion` is explicitly qualified so any
future `pkgversion` introduced in scope cannot accidentally shadow it.
"""
function _workbench_pkg_version_string(mod::Module)
    v = try
        Base.pkgversion(mod)
    catch
        nothing
    end
    return v === nothing ? "unknown" : string(v)
end

"""
Fingerprint of the runtime Julia version and load-bearing analysis dependencies.

Mixed into cache keys so that upgrades to Julia, BifurcationKit, DifferentialEquations,
or ForwardDiff invalidate cached results — otherwise a behavior change in one of those
packages would silently be hidden by stale cached payloads. Local source changes are
covered separately by `_workbench_implementation_fingerprint`.

Values are concrete strings (not `Any`) so downstream stable-repr / hash behaviour is
predictable and the dict's element type cannot drift accidentally.

Memoised under a lock: the fingerprint is constant within a Julia process but is
read once per cache-key / skeleton-metadata construction, which adds up over the
course of an atlas run. Double-checked locking keeps the hot path lock-free after
the first call and the lock body only runs on cold start (and on the rare race
when two threads happen to first-call concurrently). Returns the same `Dict` on
every call after init — callers must treat it as immutable.
"""
function _workbench_runtime_fingerprint()
    cached = _WORKBENCH_RUNTIME_FINGERPRINT_REF[]
    !isnothing(cached) && return cached
    return lock(_WORKBENCH_RUNTIME_FINGERPRINT_LOCK) do
        existing = _WORKBENCH_RUNTIME_FINGERPRINT_REF[]
        !isnothing(existing) && return existing
        computed = Dict{String, String}(
            "julia" => string(VERSION),
            # The analysis logic lives in DynamicsKit, so its version must invalidate caches too.
            "dynamicsKit" => _workbench_pkg_version_string(DynamicsKit),
            "bifurcationKit" => _workbench_pkg_version_string(BifurcationKit),
            "differentialEquations" => _workbench_pkg_version_string(DifferentialEquations),
            "forwardDiff" => _workbench_pkg_version_string(ForwardDiff)
        )
        _WORKBENCH_RUNTIME_FINGERPRINT_REF[] = computed
        return computed
    end
end

function _workbench_source_files(root::AbstractString)
    files = String[]
    function visit(dir::String)
        for entry in sort!(readdir(dir; join=true))
            if isdir(entry)
                visit(entry)
            elseif isfile(entry) && endswith(entry, ".jl")
                push!(files, normpath(entry))
            end
        end
    end
    visit(normpath(root))
    return files
end

_workbench_source_file_hash(path::AbstractString) = bytes2hex(sha1(read(path)))

"""
Fingerprint of the loaded workbench implementation source.

Runtime dependency versions alone do not invalidate caches when analysis logic
changes. This source-tree fingerprint is mixed into workbench result-cache keys
and grid/sample/skeleton cache metadata so stale artifacts from older local code
are not reused after implementation edits.
"""
function _workbench_implementation_fingerprint()
    cached = _WORKBENCH_IMPLEMENTATION_FINGERPRINT_REF[]
    !isnothing(cached) && return cached
    return lock(_WORKBENCH_IMPLEMENTATION_FINGERPRINT_LOCK) do
        existing = _WORKBENCH_IMPLEMENTATION_FINGERPRINT_REF[]
        !isnothing(existing) && return existing
        source_root = @__DIR__   # this package's src/ tree (the workbench implementation)
        files = _workbench_source_files(source_root)
        file_entries = Dict{String, String}[
            Dict(
                "path" => replace(relpath(path, source_root), '\\' => '/'),
                "sha1" => _workbench_source_file_hash(path)
            )
            for path in files
        ]
        tree_payload = Dict(
            "version" => _WORKBENCH_IMPLEMENTATION_FINGERPRINT_VERSION,
            "files" => file_entries
        )
        computed = Dict{String, Any}(
            "version" => _WORKBENCH_IMPLEMENTATION_FINGERPRINT_VERSION,
            "sourceRoot" => "src",
            "sourceTreeHash" => bytes2hex(sha1(Vector{UInt8}(codeunits(_stable_repr(tree_payload))))),
            "fileCount" => length(file_entries),
            "files" => file_entries
        )
        _WORKBENCH_IMPLEMENTATION_FINGERPRINT_REF[] = computed
        return computed
    end
end

function _workbench_result_key(analysis_type::AbstractString,
                               system_key::AbstractString,
                               system_options::AbstractDict{<:AbstractString, <:Any},
                               import_source::AbstractDict{<:AbstractString, <:Any},
                               base_params::AbstractVector,
                               run_config::AbstractDict{<:AbstractString, <:Any})
    payload = Dict(
        "schemaVersion" => _WORKBENCH_RESULT_SCHEMA_VERSION,
        "runtime" => _workbench_runtime_fingerprint(),
        "implementation" => _workbench_implementation_fingerprint(),
        "analysisType" => String(analysis_type),
        "systemKey" => String(system_key),
        "systemOptions" => _plain(system_options),
        "importSource" => _workbench_import_fingerprint(import_source),
        "baseParams" => collect(Float64, base_params),
        "runConfig" => _plain(run_config)
    )
    return bytes2hex(sha1(Vector{UInt8}(codeunits(_stable_repr(payload)))))
end

function _workbench_log_path(session_id::AbstractString, analysis_type::AbstractString, system_key::AbstractString)
    log_dir = _workbench_log_dir()
    mkpath(log_dir)
    stamp = Dates.format(now(), dateformat"yyyymmdd_HHMMSS")
    safe_system = replace(String(system_key), ':' => '_')
    joinpath(log_dir, "$(stamp)_$(analysis_type)_$(safe_system)_$(session_id).log")
end

function _workbench_result_path(cache_key::AbstractString, analysis_type::AbstractString, system_key::AbstractString)
    result_dir = _workbench_result_dir()
    mkpath(result_dir)
    safe_system = replace(String(system_key), ':' => '_')
    joinpath(result_dir, "$(analysis_type)_$(safe_system)_$(cache_key).jld2")
end

function _workbench_skeleton_cache_path(cache_key::AbstractString, system_key::AbstractString)
    skeleton_cache_dir = _workbench_skeleton_cache_dir()
    mkpath(skeleton_cache_dir)
    safe_system = replace(String(system_key), ':' => '_')
    joinpath(skeleton_cache_dir, "skeleton_$(safe_system)_$(cache_key).jld2")
end

function _workbench_skeleton_cache_payload(system_key::AbstractString,
                                           system_options::AbstractDict{<:AbstractString, <:Any},
                                           import_source::AbstractDict{<:AbstractString, <:Any},
                                           base_params::AbstractVector,
                                           run_config::AbstractDict{<:AbstractString, <:Any},
                                           periods::AbstractVector{<:Integer},
                                           param_value::Real;
                                           analysis_type::AbstractString,
                                           search_min::Union{Nothing, AbstractVector}=nothing,
                                           search_max::Union{Nothing, AbstractVector}=nothing,
                                           seed_points::Union{Nothing, AbstractVector}=nothing,
                                           n_initial::Int,
                                           tol::Float64,
                                           max_iter::Int,
                                           fd_step::Union{Nothing, Float64}=nothing,
                                           solver_name::AbstractString="",
                                           reltol::Union{Nothing, Float64}=nothing,
                                           abstol::Union{Nothing, Float64}=nothing,
                                           initial_point::Union{Nothing, AbstractVector}=nothing,
                                           tmax::Union{Nothing, Float64}=nothing,
                                           min_crossing_time::Union{Nothing, Float64}=nothing,
                                           threaded::Bool=false)
    metadata = Dict(
        "schemaVersion" => _WORKBENCH_RESULT_SCHEMA_VERSION,
        "runtime" => _workbench_runtime_fingerprint(),
        "implementation" => _workbench_implementation_fingerprint(),
        "cacheType" => "skeleton",
        "analysisType" => String(analysis_type),
        "systemKey" => String(system_key),
        "systemOptions" => _plain(system_options),
        "importSource" => _workbench_import_fingerprint(import_source),
        "baseParams" => collect(Float64, base_params),
        "runConfigSubset" => Dict(
            "bifurcationParam" => _as_string(get(run_config, "bifurcationParam", ""), ""),
            "linkedBifurcationParams" => _plain(get(run_config, "linkedBifurcationParams", String[])),
            "reuseNeighborSeeds" => _as_bool(get(run_config, "reuseNeighborSeeds", false), false),
            "threaded" => _as_bool(get(run_config, "threaded", false), false)
        ),
        "periods" => Int[periods...],
        "paramValue" => Float64(param_value),
        "searchMin" => isnothing(search_min) ? nothing : collect(Float64, search_min),
        "searchMax" => isnothing(search_max) ? nothing : collect(Float64, search_max),
        "seedPoints" => isnothing(seed_points) ? nothing : [collect(Float64, point) for point in seed_points],
        "initialPoint" => isnothing(initial_point) ? nothing : collect(Float64, initial_point),
        "nInitial" => n_initial,
        "tol" => tol,
        "maxIter" => max_iter,
        "fdStep" => fd_step,
        "solver" => String(solver_name),
        "reltol" => reltol,
        "abstol" => abstol,
        "tmax" => tmax,
        "minCrossingTime" => min_crossing_time,
        "threadedSkeleton" => threaded
    )
    cache_key = bytes2hex(sha1(Vector{UInt8}(codeunits(_stable_repr(metadata)))))
    return Dict(
        "key" => cache_key,
        "metadata" => metadata,
        "file" => _workbench_skeleton_cache_path(cache_key, system_key),
        "enabled" => _as_bool(get(run_config, "fileCache", true), true)
    )
end

function _workbench_optional_initial_point_override(run_config::AbstractDict{<:AbstractString, <:Any};
                                                    key::AbstractString="initialPoint")
    raw = get(run_config, key, nothing)
    isnothing(raw) && return nothing
    parsed = _as_float_vector(raw, Float64[])
    return isempty(parsed) ? nothing : parsed
end

function _workbench_initial_point_override(sys::DynamicalSystem,
                                           run_config::AbstractDict{<:AbstractString, <:Any};
                                           key::AbstractString="initialPoint")
    override = _workbench_optional_initial_point_override(run_config; key=key)
    return _grid_cache_initial_point(sys, override)
end

function _workbench_solver_name(solver)
    isnothing(solver) && return ""
    return string(typeof(solver))
end

function _cache_metadata_matches(actual, expected)
    isempty(expected) && return true
    actual isa AbstractDict || return false
    for (key, expected_value) in pairs(expected)
        if String(key) == "paramValues"
            actual_param = get(actual, "paramValue", nothing)
            actual_param in expected_value || return false
            continue
        end

        actual_value = get(actual, key, nothing)
        if expected_value isa AbstractDict
            _cache_metadata_matches(actual_value, expected_value) || return false
        elseif String(key) == "periods" && expected_value isa AbstractVector && actual_value isa AbstractVector
            all(item -> item in expected_value, actual_value) || return false
        else
            _stable_repr(actual_value) == _stable_repr(expected_value) || return false
        end
    end
    return true
end

function _workbench_cache_files(dir::AbstractString; suffix::AbstractString=".jld2")
    isdir(dir) || return String[]
    sort!(String[joinpath(dir, name) for name in readdir(dir) if endswith(name, suffix)])
end

function _skeleton_cache_metadata_from_file(file_path::AbstractString)
    try
        return JLD2.load(String(file_path), "metadata")
    catch
        return Dict{String, Any}()
    end
end

function _matching_skeleton_cache_files(expected::AbstractDict{<:AbstractString, <:Any})
    matches = String[]
    for file_path in _workbench_cache_files(_workbench_skeleton_cache_dir())
        metadata = _skeleton_cache_metadata_from_file(file_path)
        _cache_metadata_matches(metadata, expected) && push!(matches, file_path)
    end
    return matches
end

_grid_cache_requested_cells(grid::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)}) =
    (grid.x_steps + 1) * (grid.y_steps + 1)

function _grid_cache_range_matches(requested::Real, cached::Real)
    req = Float64(requested)
    got = Float64(cached)
    scale = max(abs(req), abs(got), 1.0)
    return isapprox(req, got; atol=scale * 1e-12, rtol=1e-12)
end

function _grid_cache_subset_indices(requested_steps::Integer, cached_steps::Integer)
    req = Int(requested_steps)
    cached = Int(cached_steps)
    req < 1 && return nothing
    cached < req && return nothing
    cached % req == 0 || return nothing
    ratio = cached ÷ req
    return Int[((idx - 1) * ratio) + 1 for idx in 1:(req + 1)]
end

function _grid_axis_cache_alignment(requested_min::Real,
                                    requested_max::Real,
                                    requested_steps::Integer,
                                    cached_min::Real,
                                    cached_max::Real,
                                    cached_steps::Integer)
    req = Int(requested_steps)
    cached = Int(cached_steps)
    req < 1 && return nothing
    cached < 1 && return nothing
    _grid_cache_range_matches(requested_min, cached_min) || return nothing
    _grid_cache_range_matches(requested_max, cached_max) || return nothing

    requested_to_cached = zeros(Int, req + 1)
    relation = :equal
    ratio = 1
    subset = nothing

    if req == cached
        requested_to_cached .= 1:(req + 1)
    elseif req % cached == 0
        relation = :refine
        ratio = req ÷ cached
        for idx in 1:(req + 1)
            if (idx - 1) % ratio == 0
                requested_to_cached[idx] = ((idx - 1) ÷ ratio) + 1
            end
        end
    else
        subset = _grid_cache_subset_indices(req, cached)
    end

    if !isnothing(subset)
        relation = :coarsen
        ratio = cached ÷ req
        requested_to_cached .= subset
    elseif req != cached && req % cached != 0
        return nothing
    end

    return (
        relation=relation,
        ratio=ratio,
        requested_to_cached=requested_to_cached,
        reusable_count=count(>(0), requested_to_cached),
        subset_indices=subset
    )
end

function _grid_cache_alignment(requested::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)},
                               cached::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)})
    x_alignment = _grid_axis_cache_alignment(
        requested.x_min,
        requested.x_max,
        requested.x_steps,
        cached.x_min,
        cached.x_max,
        cached.x_steps
    )
    y_alignment = _grid_axis_cache_alignment(
        requested.y_min,
        requested.y_max,
        requested.y_steps,
        cached.y_min,
        cached.y_max,
        cached.y_steps
    )
    (isnothing(x_alignment) || isnothing(y_alignment)) && return nothing
    return (
        x=x_alignment,
        y=y_alignment,
        reusable_cells=x_alignment.reusable_count * y_alignment.reusable_count,
        requested_cells=_grid_cache_requested_cells(requested),
        cached_cells=_grid_cache_requested_cells(cached)
    )
end

function _grid_cache_can_reuse(requested::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)},
                               cached::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)})
    alignment = _grid_cache_alignment(requested, cached)
    return !isnothing(alignment) && alignment.reusable_cells > 0
end

_sample_cache_requested_samples(line::NamedTuple{(:param_min, :param_max, :param_steps)}) = line.param_steps + 1

function _sample_cache_line(; param_min::Real, param_max::Real, param_steps::Integer)
    return (
        param_min=Float64(param_min),
        param_max=Float64(param_max),
        param_steps=Int(param_steps)
    )
end

function _sample_cache_alignment(requested::NamedTuple{(:param_min, :param_max, :param_steps)},
                                 cached::NamedTuple{(:param_min, :param_max, :param_steps)})
    axis_alignment = _grid_axis_cache_alignment(
        requested.param_min,
        requested.param_max,
        requested.param_steps,
        cached.param_min,
        cached.param_max,
        cached.param_steps
    )
    isnothing(axis_alignment) && return nothing
    return (
        relation=axis_alignment.relation,
        ratio=axis_alignment.ratio,
        requested_to_cached=axis_alignment.requested_to_cached,
        reusable_samples=axis_alignment.reusable_count,
        requested_samples=_sample_cache_requested_samples(requested),
        cached_samples=_sample_cache_requested_samples(cached),
        subset_indices=axis_alignment.subset_indices
    )
end

function _sample_cache_can_reuse(requested::NamedTuple{(:param_min, :param_max, :param_steps)},
                                 cached::NamedTuple{(:param_min, :param_max, :param_steps)})
    alignment = _sample_cache_alignment(requested, cached)
    return !isnothing(alignment) && alignment.reusable_samples > 0
end

function _grid_cache_key(metadata::AbstractDict{<:AbstractString, <:Any})
    return bytes2hex(sha1(Vector{UInt8}(codeunits(_stable_repr(metadata)))))
end

function _grid_cache_grid(; x_min::Real, x_max::Real, x_steps::Integer, y_min::Real, y_max::Real, y_steps::Integer)
    return (
        x_min=Float64(x_min),
        x_max=Float64(x_max),
        x_steps=Int(x_steps),
        y_min=Float64(y_min),
        y_max=Float64(y_max),
        y_steps=Int(y_steps)
    )
end

function _grid_cache_grid_payload(grid::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)})
    return Dict(
        "xMin" => grid.x_min,
        "xMax" => grid.x_max,
        "xSteps" => grid.x_steps,
        "yMin" => grid.y_min,
        "yMax" => grid.y_max,
        "ySteps" => grid.y_steps
    )
end

function _grid_cache_grid_from_payload(data::AbstractDict{<:AbstractString, <:Any})
    return _grid_cache_grid(
        x_min=_as_float(get(data, "xMin", 0.0), 0.0),
        x_max=_as_float(get(data, "xMax", 0.0), 0.0),
        x_steps=_as_int(get(data, "xSteps", 0), 0),
        y_min=_as_float(get(data, "yMin", 0.0), 0.0),
        y_max=_as_float(get(data, "yMax", 0.0), 0.0),
        y_steps=_as_int(get(data, "ySteps", 0), 0)
    )
end

function _sample_cache_line_payload(line::NamedTuple{(:param_min, :param_max, :param_steps)})
    return Dict(
        "paramMin" => line.param_min,
        "paramMax" => line.param_max,
        "paramSteps" => line.param_steps
    )
end

function _sample_cache_line_from_payload(data::AbstractDict{<:AbstractString, <:Any})
    return _sample_cache_line(
        param_min=_as_float(get(data, "paramMin", 0.0), 0.0),
        param_max=_as_float(get(data, "paramMax", 0.0), 0.0),
        param_steps=_as_int(get(data, "paramSteps", 0), 0)
    )
end

function _grid_cache_values(grid::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)})
    return (
        collect(range(grid.x_min, grid.x_max, length=grid.x_steps + 1)),
        collect(range(grid.y_min, grid.y_max, length=grid.y_steps + 1))
    )
end

_sample_cache_values(line::NamedTuple{(:param_min, :param_max, :param_steps)}) =
    collect(range(line.param_min, line.param_max, length=line.param_steps + 1))

function _workbench_cache_path_component(value::AbstractString; fallback::AbstractString="cache")
    raw = String(value)
    label = replace(raw, r"[^A-Za-z0-9_.-]+" => "_")
    label = replace(label, r"_+" => "_")
    label = strip(label, ['_', '.', '-'])
    isempty(label) && (label = String(fallback))
    length(label) > 48 && (label = first(label, 48))
    digest = bytes2hex(sha1(Vector{UInt8}(codeunits(raw))))[1:12]
    return "$(label)_$(digest)"
end

function _workbench_grid_cache_path(family_key::AbstractString,
                                    analysis_type::AbstractString,
                                    system_key::AbstractString,
                                    grid::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)})
    grid_dir = _workbench_grid_cache_dir()
    mkpath(grid_dir)
    safe_analysis = _workbench_cache_path_component(analysis_type; fallback="analysis")
    safe_system = _workbench_cache_path_component(system_key; fallback="system")
    layout = "x$(grid.x_steps)_y$(grid.y_steps)"
    return joinpath(grid_dir, "$(safe_analysis)_$(safe_system)_$(family_key)_$(layout).jld2")
end

function _workbench_sample_cache_path(family_key::AbstractString,
                                      analysis_type::AbstractString,
                                      system_key::AbstractString,
                                      line::NamedTuple{(:param_min, :param_max, :param_steps)})
    grid_dir = _workbench_grid_cache_dir()
    mkpath(grid_dir)
    safe_analysis = _workbench_cache_path_component(analysis_type; fallback="analysis")
    safe_system = _workbench_cache_path_component(system_key; fallback="system")
    layout = "p$(line.param_steps)"
    return joinpath(grid_dir, "$(safe_analysis)_$(safe_system)_$(family_key)_$(layout).jld2")
end

function _atomic_jldsave(file_path::AbstractString; kwargs...)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    temp_path = joinpath(dir, ".$((basename(file_path))).$(uuid4()).tmp")
    try
        jldsave(temp_path; kwargs...)
        mv(temp_path, file_path; force=true)
    catch
        isfile(temp_path) && rm(temp_path; force=true)
        rethrow()
    end
    return file_path
end

function _grid_cache_metadata_from_file(file_path::AbstractString)
    try
        return JLD2.load(String(file_path), "metadata")
    catch
        return Dict{String, Any}()
    end
end

function _matching_grid_cache_files(expected::AbstractDict{<:AbstractString, <:Any};
                                    cache_type::Union{Nothing, AbstractString}=nothing,
                                    analysis_type::Union{Nothing, AbstractString}=nothing)
    matches = String[]
    for file_path in _workbench_cache_files(_workbench_grid_cache_dir())
        metadata = _grid_cache_metadata_from_file(file_path)
        !isnothing(cache_type) && _as_string(get(metadata, "cacheType", ""), "") != String(cache_type) && continue
        !isnothing(analysis_type) && _as_string(get(metadata, "analysisType", ""), "") != String(analysis_type) && continue
        _cache_metadata_matches(metadata, expected) && push!(matches, file_path)
    end
    return matches
end

function _grid_cache_spec(analysis_type::AbstractString,
                          system_key::AbstractString,
                          metadata::AbstractDict{<:AbstractString, <:Any},
                          requested_grid::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)};
                          enabled::Bool,
                          disabled_reason::Union{Nothing, String}=nothing)
    family_key = _grid_cache_key(metadata)
    return Dict(
        "analysisType" => String(analysis_type),
        "familyMetadata" => Dict{String, Any}(metadata),
        "familyKey" => family_key,
        "requestedGrid" => requested_grid,
        "requestedCells" => _grid_cache_requested_cells(requested_grid),
        "targetFile" => _workbench_grid_cache_path(family_key, analysis_type, system_key, requested_grid),
        "enabled" => enabled,
        "disabledReason" => disabled_reason
    )
end

function _sample_cache_spec(analysis_type::AbstractString,
                            system_key::AbstractString,
                            metadata::AbstractDict{<:AbstractString, <:Any},
                            requested_line::NamedTuple{(:param_min, :param_max, :param_steps)};
                            enabled::Bool,
                            disabled_reason::Union{Nothing, String}=nothing)
    family_key = _grid_cache_key(metadata)
    return Dict(
        "analysisType" => String(analysis_type),
        "familyMetadata" => Dict{String, Any}(metadata),
        "familyKey" => family_key,
        "requestedLine" => requested_line,
        "requestedCells" => _sample_cache_requested_samples(requested_line),
        "targetFile" => _workbench_sample_cache_path(family_key, analysis_type, system_key, requested_line),
        "enabled" => enabled,
        "disabledReason" => disabled_reason
    )
end

_empty_point_block(dim::Integer) = zeros(Float64, 0, Int(dim))

function _point_block_matrix(points::AbstractVector, dim::Integer)
    block = Matrix{Float64}(undef, length(points), Int(dim))
    @inbounds for i in eachindex(points)
        point = points[i]
        for j in 1:Int(dim)
            block[i, j] = Float64(point[j])
        end
    end
    return block
end

function _normalize_point_block(raw_block, point_dim::Integer)
    dim = Int(point_dim)
    isnothing(raw_block) && return _empty_point_block(dim)
    if raw_block isa AbstractMatrix
        size(raw_block, 2) == dim || return nothing
        block = Matrix{Float64}(undef, size(raw_block, 1), dim)
        @inbounds for i in 1:size(raw_block, 1), j in 1:dim
            block[i, j] = Float64(raw_block[i, j])
        end
        return block
    elseif raw_block isa AbstractVector
        isempty(raw_block) && return _empty_point_block(dim)
        first_point = first(raw_block)
        length(first_point) == dim || return nothing
        return _point_block_matrix(raw_block, dim)
    end
    return nothing
end

function _load_grid_cache(file_path::AbstractString,
                          expected_metadata::AbstractDict{<:AbstractString, <:Any};
                          log::Union{Nothing, Function}=nothing)
    try
        raw = JLD2.load(String(file_path))
        metadata = _jsonish_dict(get(raw, "metadata", Dict{String, Any}()))
        _cache_metadata_matches(metadata, expected_metadata) || return nothing

        grid = _grid_cache_grid_from_payload(_jsonish_dict(get(raw, "grid", Dict{String, Any}())))
        periodicity_raw = get(raw, "periodicity", nothing)
        isnothing(periodicity_raw) && return nothing
        periodicity = Int.(periodicity_raw)
        computed_mask_raw = get(raw, "computedMask", nothing)
        computed_mask = isnothing(computed_mask_raw) ? trues(size(periodicity)) : Bool.(computed_mask_raw)
        size(periodicity) == (grid.x_steps + 1, grid.y_steps + 1) || return nothing
        size(computed_mask) == size(periodicity) || return nothing
        default_x, default_y = _grid_cache_values(grid)
        optional_matrix(key::AbstractString, ::Type{T}) where {T} = begin
            raw_matrix = get(raw, key, nothing)
            isnothing(raw_matrix) && return nothing
            matrix = T.(raw_matrix)
            return size(matrix) == size(periodicity) ? matrix : nothing
        end

        return Dict(
            "file" => String(file_path),
            "metadata" => metadata,
            "grid" => grid,
            "periodicity" => periodicity,
            "computedMask" => computed_mask,
            "statusCodes" => optional_matrix("statusCodes", Int),
            "closureErrors" => optional_matrix("closureErrors", Float64),
            "closureCandidatePeriods" => optional_matrix("closureCandidatePeriods", Int),
            "observedPoints" => optional_matrix("observedPoints", Int),
            "closureConfidence" => optional_matrix("closureConfidence", Float64),
            "lyapunovExponents" => optional_matrix("lyapunovExponents", Float64),
            "lyapunovStatusCodes" => optional_matrix("lyapunovStatusCodes", Int),
            "lyapunovEstimationStatusCodes" => optional_matrix("lyapunovEstimationStatusCodes", Int),
            "lyapunovSampleCounts" => optional_matrix("lyapunovSampleCounts", Int),
            "xValues" => _as_float_vector(get(raw, "xValues", Float64[]), default_x),
            "yValues" => _as_float_vector(get(raw, "yValues", Float64[]), default_y)
        )
    catch err
        bt = catch_backtrace()
        !isnothing(log) && log("WARNING: Failed to load grid cache '$(file_path)'; ignoring it. $(sprint(io -> showerror(io, err, bt)))")
        return nothing
    end
end

function _load_bruteforce_sample_cache(file_path::AbstractString,
                                       expected_metadata::AbstractDict{<:AbstractString, <:Any};
                                       log::Union{Nothing, Function}=nothing)
    try
        raw = JLD2.load(String(file_path))
        metadata = _jsonish_dict(get(raw, "metadata", Dict{String, Any}()))
        _cache_metadata_matches(metadata, expected_metadata) || return nothing

        line = _sample_cache_line_from_payload(_jsonish_dict(get(raw, "line", Dict{String, Any}())))
        point_dim = _as_int(get(raw, "pointDim", 0), 0)
        point_dim >= 0 || return nothing
        block_count = _sample_cache_requested_samples(line)
        point_blocks_raw = get(raw, "pointBlocks", nothing)
        point_blocks_raw isa AbstractVector || return nothing
        length(point_blocks_raw) == block_count || return nothing

        point_blocks = Matrix{Float64}[]
        sizehint!(point_blocks, block_count)
        for raw_block in point_blocks_raw
            block = _normalize_point_block(raw_block, point_dim)
            isnothing(block) && return nothing
            push!(point_blocks, block)
        end

        computed_mask_raw = get(raw, "computedMask", nothing)
        computed_mask = isnothing(computed_mask_raw) ? trues(block_count) : Bool.(computed_mask_raw)
        length(computed_mask) == block_count || return nothing

        return Dict(
            "file" => String(file_path),
            "metadata" => metadata,
            "line" => line,
            "pointDim" => point_dim,
            "paramValues" => _as_float_vector(get(raw, "paramValues", Float64[]), _sample_cache_values(line)),
            "pointBlocks" => point_blocks,
            "computedMask" => computed_mask
        )
    catch err
        bt = catch_backtrace()
        !isnothing(log) && log("WARNING: Failed to load brute-force sample cache '$(file_path)'; ignoring it. $(sprint(io -> showerror(io, err, bt)))")
        return nothing
    end
end

function _store_grid_cache(file_path::AbstractString,
                           metadata::AbstractDict{<:AbstractString, <:Any},
                           grid::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)},
                           x_values::AbstractVector,
                           y_values::AbstractVector,
                           periodicity::AbstractMatrix{<:Integer},
                           computed_mask::AbstractMatrix{Bool};
                           status_codes::Union{Nothing, AbstractMatrix{<:Integer}}=nothing,
                            closure_errors::Union{Nothing, AbstractMatrix{<:Real}}=nothing,
                            closure_candidate_periods::Union{Nothing, AbstractMatrix{<:Integer}}=nothing,
                            observed_points::Union{Nothing, AbstractMatrix{<:Integer}}=nothing,
                            closure_confidence::Union{Nothing, AbstractMatrix{<:Real}}=nothing,
                            lyapunov_exponents::Union{Nothing, AbstractMatrix{<:Real}}=nothing,
                            lyapunov_status_codes::Union{Nothing, AbstractMatrix{<:Integer}}=nothing,
                            lyapunov_estimation_status_codes::Union{Nothing, AbstractMatrix{<:Integer}}=nothing,
                            lyapunov_sample_counts::Union{Nothing, AbstractMatrix{<:Integer}}=nothing)
    payload = Dict{Symbol, Any}(
        :metadata => _plain(metadata),
        :grid => _grid_cache_grid_payload(grid),
        :xValues => collect(Float64, x_values),
        :yValues => collect(Float64, y_values),
        :periodicity => Int.(periodicity),
        :computedMask => BitMatrix(computed_mask)
    )
    isnothing(status_codes) || (payload[:statusCodes] = Int.(status_codes))
    isnothing(closure_errors) || (payload[:closureErrors] = Float64.(closure_errors))
    isnothing(closure_candidate_periods) || (payload[:closureCandidatePeriods] = Int.(closure_candidate_periods))
    isnothing(observed_points) || (payload[:observedPoints] = Int.(observed_points))
    isnothing(closure_confidence) || (payload[:closureConfidence] = Float64.(closure_confidence))
    isnothing(lyapunov_exponents) || (payload[:lyapunovExponents] = Float64.(lyapunov_exponents))
    isnothing(lyapunov_status_codes) || (payload[:lyapunovStatusCodes] = Int.(lyapunov_status_codes))
    isnothing(lyapunov_estimation_status_codes) || (payload[:lyapunovEstimationStatusCodes] = Int.(lyapunov_estimation_status_codes))
    isnothing(lyapunov_sample_counts) || (payload[:lyapunovSampleCounts] = Int.(lyapunov_sample_counts))
    _atomic_jldsave(
        String(file_path);
        payload...
    )
    return file_path
end

function _store_bruteforce_sample_cache(file_path::AbstractString,
                                        metadata::AbstractDict{<:AbstractString, <:Any},
                                        line::NamedTuple{(:param_min, :param_max, :param_steps)},
                                        param_values::AbstractVector,
                                        point_blocks::AbstractVector{<:AbstractMatrix},
                                        computed_mask::AbstractVector{Bool},
                                        point_dim::Integer)
    _atomic_jldsave(
        String(file_path);
        metadata=_plain(metadata),
        line=_sample_cache_line_payload(line),
        pointDim=Int(point_dim),
        paramValues=collect(Float64, param_values),
        pointBlocks=[Matrix{Float64}(block) for block in point_blocks],
        computedMask=BitVector(computed_mask)
    )
    return file_path
end

function _grid_cache_reusable_cells(alignment, computed_mask::AbstractMatrix{Bool})
    reused = 0
    x_map = alignment.x.requested_to_cached
    y_map = alignment.y.requested_to_cached
    @inbounds for i in eachindex(x_map)
        ci = x_map[i]
        ci == 0 && continue
        for j in eachindex(y_map)
            cj = y_map[j]
            cj == 0 && continue
            reused += computed_mask[ci, cj] ? 1 : 0
        end
    end
    return reused
end

function _sample_cache_reusable_samples(alignment, computed_mask::AbstractVector{Bool})
    reused = 0
    for cached_idx in alignment.requested_to_cached
        cached_idx == 0 && continue
        reused += computed_mask[cached_idx] ? 1 : 0
    end
    return reused
end

function _select_grid_cache_entry(cache_spec::AbstractDict{<:AbstractString, <:Any}; log::Union{Nothing, Function}=nothing)
    expected_metadata = cache_spec["familyMetadata"]
    requested_grid = cache_spec["requestedGrid"]
    analysis_type = _as_string(get(cache_spec, "analysisType", ""), "")
    best_entry = nothing
    best_reused = -1
    best_cached_cells = -1
    for file_path in _matching_grid_cache_files(expected_metadata; cache_type="grid", analysis_type=analysis_type)
        entry = _load_grid_cache(file_path, expected_metadata; log=log)
        isnothing(entry) && continue
        alignment = _grid_cache_alignment(requested_grid, entry["grid"])
        isnothing(alignment) && continue
        reusable = _grid_cache_reusable_cells(alignment, entry["computedMask"])
        if reusable > best_reused || (reusable == best_reused && alignment.cached_cells > best_cached_cells)
            entry["alignment"] = alignment
            entry["reusableCells"] = reusable
            best_entry = entry
            best_reused = reusable
            best_cached_cells = alignment.cached_cells
        end
    end
    return best_entry
end

function _select_sample_cache_entry(cache_spec::AbstractDict{<:AbstractString, <:Any}; log::Union{Nothing, Function}=nothing)
    expected_metadata = cache_spec["familyMetadata"]
    requested_line = cache_spec["requestedLine"]
    analysis_type = _as_string(get(cache_spec, "analysisType", ""), "")
    best_entry = nothing
    best_reused = -1
    best_cached_samples = -1
    for file_path in _matching_grid_cache_files(expected_metadata; cache_type="sample", analysis_type=analysis_type)
        entry = _load_bruteforce_sample_cache(file_path, expected_metadata; log=log)
        isnothing(entry) && continue
        alignment = _sample_cache_alignment(requested_line, entry["line"])
        isnothing(alignment) && continue
        reusable = _sample_cache_reusable_samples(alignment, entry["computedMask"])
        if reusable > best_reused || (reusable == best_reused && alignment.cached_samples > best_cached_samples)
            entry["alignment"] = alignment
            entry["reusableSamples"] = reusable
            best_entry = entry
            best_reused = reusable
            best_cached_samples = alignment.cached_samples
        end
    end
    return best_entry
end

function _apply_grid_cache_entry!(periodicity::AbstractMatrix{<:Integer},
                                  computed_mask::AbstractMatrix{Bool},
                                  entry::AbstractDict{<:AbstractString, <:Any};
                                  status_codes::Union{Nothing, AbstractMatrix{Int}}=nothing,
                                  closure_errors::Union{Nothing, AbstractMatrix{Float64}}=nothing,
                                  closure_candidate_periods::Union{Nothing, AbstractMatrix{Int}}=nothing,
                                  observed_points::Union{Nothing, AbstractMatrix{Int}}=nothing,
                                  closure_confidence::Union{Nothing, AbstractMatrix{Float64}}=nothing,
                                  lyapunov_exponents::Union{Nothing, AbstractMatrix{Float64}}=nothing,
                                  lyapunov_status_codes::Union{Nothing, AbstractMatrix{Int}}=nothing,
                                  lyapunov_estimation_status_codes::Union{Nothing, AbstractMatrix{Int}}=nothing,
                                  lyapunov_sample_counts::Union{Nothing, AbstractMatrix{Int}}=nothing)
    alignment = entry["alignment"]
    x_map = alignment.x.requested_to_cached
    y_map = alignment.y.requested_to_cached
    cached_periodicity = entry["periodicity"]
    cached_mask = entry["computedMask"]
    cached_status = get(entry, "statusCodes", nothing)
    cached_errors = get(entry, "closureErrors", nothing)
    cached_candidates = get(entry, "closureCandidatePeriods", nothing)
    cached_observed = get(entry, "observedPoints", nothing)
    cached_confidence = get(entry, "closureConfidence", nothing)
    cached_lyapunov_exponents = get(entry, "lyapunovExponents", nothing)
    cached_lyapunov_status = get(entry, "lyapunovStatusCodes", nothing)
    cached_lyapunov_estimation_status = get(entry, "lyapunovEstimationStatusCodes", nothing)
    cached_lyapunov_samples = get(entry, "lyapunovSampleCounts", nothing)
    reused = 0
    @inbounds for i in eachindex(x_map)
        ci = x_map[i]
        ci == 0 && continue
        for j in eachindex(y_map)
            cj = y_map[j]
            cj == 0 && continue
            cached_mask[ci, cj] || continue
            periodicity[i, j] = cached_periodicity[ci, cj]
            (!isnothing(status_codes) && !isnothing(cached_status)) && (status_codes[i, j] = cached_status[ci, cj])
            (!isnothing(closure_errors) && !isnothing(cached_errors)) && (closure_errors[i, j] = cached_errors[ci, cj])
            (!isnothing(closure_candidate_periods) && !isnothing(cached_candidates)) && (closure_candidate_periods[i, j] = cached_candidates[ci, cj])
            (!isnothing(observed_points) && !isnothing(cached_observed)) && (observed_points[i, j] = cached_observed[ci, cj])
            (!isnothing(closure_confidence) && !isnothing(cached_confidence)) && (closure_confidence[i, j] = cached_confidence[ci, cj])
            (!isnothing(lyapunov_exponents) && !isnothing(cached_lyapunov_exponents)) && (lyapunov_exponents[i, j] = cached_lyapunov_exponents[ci, cj])
            (!isnothing(lyapunov_status_codes) && !isnothing(cached_lyapunov_status)) && (lyapunov_status_codes[i, j] = cached_lyapunov_status[ci, cj])
            (!isnothing(lyapunov_estimation_status_codes) && !isnothing(cached_lyapunov_estimation_status)) && (lyapunov_estimation_status_codes[i, j] = cached_lyapunov_estimation_status[ci, cj])
            (!isnothing(lyapunov_sample_counts) && !isnothing(cached_lyapunov_samples)) && (lyapunov_sample_counts[i, j] = cached_lyapunov_samples[ci, cj])
            computed_mask[i, j] = true
            reused += 1
        end
    end
    return reused
end

function _apply_sample_cache_entry!(point_blocks::Vector{Matrix{Float64}},
                                    computed_mask::AbstractVector{Bool},
                                    entry::AbstractDict{<:AbstractString, <:Any})
    alignment = entry["alignment"]
    cached_blocks = entry["pointBlocks"]
    cached_mask = entry["computedMask"]
    reused = 0
    @inbounds for i in eachindex(alignment.requested_to_cached)
        cached_idx = alignment.requested_to_cached[i]
        cached_idx == 0 && continue
        cached_mask[cached_idx] || continue
        point_blocks[i] = copy(cached_blocks[cached_idx])
        computed_mask[i] = true
        reused += 1
    end
    return reused
end

function _missing_grid_indices(computed_mask::AbstractMatrix{Bool})
    missing = CartesianIndex{2}[]
    for idx in CartesianIndices(computed_mask)
        computed_mask[idx] || push!(missing, idx)
    end
    return missing
end

_missing_sample_indices(computed_mask::AbstractVector{Bool}) = Int[idx for idx in eachindex(computed_mask) if !computed_mask[idx]]

function _grid_cache_diagnostics(cache_spec::AbstractDict{<:AbstractString, <:Any};
                                 source_file::Union{Nothing, String}=nothing,
                                 stored_file::Union{Nothing, String}=nothing,
                                 reused_cells::Int=0,
                                 computed_cells::Int=0)
    requested_cells = _as_int(get(cache_spec, "requestedCells", reused_cells + computed_cells), reused_cells + computed_cells)
    return Dict(
        "eligible" => _as_bool(get(cache_spec, "enabled", false), false),
        "hit" => reused_cells > 0,
        "reusedCells" => reused_cells,
        "computedCells" => computed_cells,
        "requestedCells" => requested_cells,
        "cacheFile" => stored_file,
        "sourceCacheFile" => source_file,
        "disabledReason" => get(cache_spec, "disabledReason", nothing),
        "familyKey" => get(cache_spec, "familyKey", nothing)
    )
end

function _sample_cache_diagnostics(cache_spec::AbstractDict{<:AbstractString, <:Any};
                                   source_file::Union{Nothing, String}=nothing,
                                   stored_file::Union{Nothing, String}=nothing,
                                   reused_samples::Int=0,
                                   computed_samples::Int=0)
    diagnostics = _grid_cache_diagnostics(
        cache_spec;
        source_file=source_file,
        stored_file=stored_file,
        reused_cells=reused_samples,
        computed_cells=computed_samples
    )
    diagnostics["reusedSamples"] = reused_samples
    diagnostics["computedSamples"] = computed_samples
    diagnostics["requestedSamples"] = _as_int(get(cache_spec, "requestedCells", reused_samples + computed_samples), reused_samples + computed_samples)
    return diagnostics
end

function _log_grid_cache_summary(prefix::AbstractString,
                                 diagnostics::AbstractDict{<:AbstractString, <:Any};
                                 log::Union{Nothing, Function}=nothing)
    isnothing(log) && return nothing
    eligible = _as_bool(get(diagnostics, "eligible", false), false)
    hit = _as_bool(get(diagnostics, "hit", false), false)
    reused = _as_int(get(diagnostics, "reusedCells", 0), 0)
    computed = _as_int(get(diagnostics, "computedCells", 0), 0)
    requested = _as_int(get(diagnostics, "requestedCells", 0), 0)
    cache_file = get(diagnostics, "cacheFile", nothing)
    source_cache_file = get(diagnostics, "sourceCacheFile", nothing)
    disabled_reason = get(diagnostics, "disabledReason", nothing)
    log("$(prefix) grid cache: eligible=$(eligible), hit=$(hit), reused=$(reused), computed=$(computed), requested=$(requested), cacheFile=$(cache_file), sourceCacheFile=$(source_cache_file), disabledReason=$(disabled_reason)")
    return nothing
end

function _grid_cache_initial_point(sys::DiscreteMap, initial_point::Union{Nothing, AbstractVector})
    return collect(Float64, isnothing(initial_point) ? zeros(SVector{sys.dim, Float64}) : SVector{sys.dim}(initial_point))
end

function _grid_cache_initial_point(sys::ContinuousODE, initial_point::Union{Nothing, AbstractVector})
    return _resolve_initial_state(sys, initial_point)
end

function _bifurcation_map_grid_cache_disabled_reason(sys::DynamicalSystem,
                                                     cfg::BifurcationMapConfig,
                                                     run_config::AbstractDict{<:AbstractString, <:Any})
    file_cache_enabled = _as_bool(get(run_config, "fileCache", true), true)
    grid_cache_requested = _as_bool(get(run_config, "mapGridCache", true), true)
    !file_cache_enabled && return "fileCache=false"
    !grid_cache_requested && return "mapGridCache=false"
    _map_multistability_enabled(cfg) && return "multistability_initial_points"
    # Per-cell switching-event diagnostics are not persisted in the grid cache, so
    # a partial cache hit would leave reused cells with empty diagnostics and the
    # switching summary would undercount. These systems are cheap discrete maps, so
    # recomputing every cell is inexpensive; skip the grid cache entirely.
    isempty(switching_events(sys)) || return "switching_event_diagnostics"
    seed_mode = _map_seed_mode(cfg)
    seed_mode == :fixed && return nothing
    return "mapSeedMode=$(String(seed_mode))"
end

function _bifurcation_map_grid_cache_spec(sys::DynamicalSystem,
                                          system_key::AbstractString,
                                          system_options::AbstractDict{<:AbstractString, <:Any},
                                          import_source::AbstractDict{<:AbstractString, <:Any},
                                          base_params::AbstractVector,
                                          cfg::BifurcationMapConfig;
                                          run_config::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                          initial_point::Union{Nothing, AbstractVector}=nothing,
                                          solver=nothing,
                                          reltol::Union{Nothing, Float64}=nothing,
                                          abstol::Union{Nothing, Float64}=nothing)
    disabled_reason = _bifurcation_map_grid_cache_disabled_reason(sys, cfg, run_config)
    enabled = isnothing(disabled_reason)
    initial_state = _grid_cache_initial_point(sys, initial_point)
    full_transient = _map_transient_budget(cfg)
    seed_mode = _map_seed_mode(cfg, full_transient)
    tile_sizes = _map_effective_tile_sizes(cfg, cfg.a_steps + 1, cfg.b_steps + 1, seed_mode)
    # Continuous 2D maps only collect/store the per-cell classification + crossing
    # diagnostics when adaptive refinement (their sole consumer) is enabled. Tagging
    # the cache family with the diagnostics version only in that case keeps lean
    # (periodicity-only) caches in a separate family from rich ones, so an
    # adaptive-on run never reuses a lean cache that lacks the arrays it needs.
    collect_diagnostics = !(sys isa ContinuousODE) || cfg.adaptive_refinement_enabled
    metadata = Dict(
        "schema" => _WORKBENCH_GRID_CACHE_SCHEMA,
        "algorithmVersion" => _WORKBENCH_GRID_CACHE_ALGORITHM_VERSION,
        "cacheType" => "grid",
        "analysisType" => "bifurcation_map",
        "systemKey" => String(system_key),
        "systemName" => sys.name,
        "systemKind" => sys isa ContinuousODE ? "continuous" : "discrete",
        "systemOptions" => _plain(system_options),
        "importSource" => _workbench_import_fingerprint(import_source),
        "runtime" => _workbench_runtime_fingerprint(),
        "implementation" => _workbench_implementation_fingerprint(),
        "baseParams" => collect(Float64, base_params),
        "xMin" => cfg.a_min,
        "xMax" => cfg.a_max,
        "yMin" => cfg.b_min,
        "yMax" => cfg.b_max,
        "aIndex" => cfg.a_index,
        "bIndex" => cfg.b_index,
        "aParam" => String(sys.param_names[cfg.a_index]),
        "bParam" => String(sys.param_names[cfg.b_index]),
        "aLinkedParamIndices" => Int[cfg.a_linked_param_indices...],
        "bLinkedParamIndices" => Int[cfg.b_linked_param_indices...],
        "maxPeriod" => cfg.max_period,
        "precision" => cfg.precision,
        "iterations" => cfg.iterations,
        "mapSeedMode" => String(seed_mode),
        "fullTransient" => full_transient,
        "neighborTransient" => _map_effective_neighbor_transient(cfg, full_transient),
        "requestedNeighborTransient" => isnothing(cfg.neighbor_transient) ? nothing : Int(cfg.neighbor_transient),
        "neighborTileSizeA" => seed_mode == :fixed ? nothing : tile_sizes.tile_size_a,
        "neighborTileSizeB" => seed_mode == :fixed ? nothing : tile_sizes.tile_size_b,
        "requestedNeighborTileSizeA" => Int(cfg.neighbor_tile_size_a),
        "requestedNeighborTileSizeB" => Int(cfg.neighbor_tile_size_b),
        "tileCount" => _map_tile_count(cfg, cfg.a_steps + 1, cfg.b_steps + 1, seed_mode),
        "divergenceBailoutEnabled" => isfinite(cfg.divergence_cutoff),
        "divergenceCutoff" => isfinite(cfg.divergence_cutoff) ? cfg.divergence_cutoff : nothing,
        "reuseNeighborSeeds" => cfg.reuse_neighbor_seeds,
        "initialPoint" => collect(Float64, initial_state),
        "multistabilityInitialPoints" => _plain(cfg.multistability_initial_points),
        "solver" => sys isa ContinuousODE ? _workbench_solver_name(solver) : nothing,
        "reltol" => sys isa ContinuousODE ? reltol : nothing,
        "abstol" => sys isa ContinuousODE ? abstol : nothing,
        "minCrossingTime" => sys isa ContinuousODE ? cfg.min_crossing_time : nothing
    )
    collect_diagnostics && (metadata["classificationDiagnosticsVersion"] = 1)
    if _map_lyapunov_enabled(cfg)
        metadata["lyapunovDiagnosticsVersion"] = 1
        metadata["lyapunovEnabled"] = true
        metadata["lyapunovIterations"] = _map_lyapunov_iterations(cfg)
        metadata["requestedLyapunovIterations"] = Int(cfg.lyapunov_iterations)
        metadata["lyapunovTransient"] = _map_lyapunov_transient(cfg)
        metadata["requestedLyapunovTransient"] = isnothing(cfg.lyapunov_transient) ? nothing : Int(cfg.lyapunov_transient)
        metadata["lyapunovPerturbation"] = cfg.lyapunov_perturbation
        metadata["lyapunovNeutralTolerance"] = cfg.lyapunov_neutral_tolerance
    end
    requested_grid = _grid_cache_grid(
        x_min=cfg.a_min,
        x_max=cfg.a_max,
        x_steps=cfg.a_steps,
        y_min=cfg.b_min,
        y_max=cfg.b_max,
        y_steps=cfg.b_steps
    )
    return _grid_cache_spec("bifurcation_map", system_key, metadata, requested_grid; enabled=enabled, disabled_reason=disabled_reason)
end

function _lyapunov_field_grid_cache_spec(sys::DynamicalSystem,
                                         system_key::AbstractString,
                                         system_options::AbstractDict{<:AbstractString, <:Any},
                                         import_source::AbstractDict{<:AbstractString, <:Any},
                                         base_params::AbstractVector,
                                         cfg::BifurcationMapConfig;
                                         run_config::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                         initial_point::Union{Nothing, AbstractVector}=nothing,
                                         solver=nothing,
                                         reltol::Union{Nothing, Float64}=nothing,
                                         abstol::Union{Nothing, Float64}=nothing)
    grid_cache_requested = _as_bool(get(run_config, "mapGridCache", true), true)
    enabled = grid_cache_requested
    disabled_reason = grid_cache_requested ? nothing : "mapGridCache=false"
    initial_state = _grid_cache_initial_point(sys, initial_point)
    metadata = Dict(
        "schema" => _WORKBENCH_GRID_CACHE_SCHEMA,
        "algorithmVersion" => _WORKBENCH_GRID_CACHE_ALGORITHM_VERSION,
        "cacheType" => "grid",
        "analysisType" => "lyapunov_field",
        "systemKey" => String(system_key),
        "systemName" => sys.name,
        "systemKind" => sys isa ContinuousODE ? "continuous" : "discrete",
        "systemOptions" => _plain(system_options),
        "importSource" => _workbench_import_fingerprint(import_source),
        "runtime" => _workbench_runtime_fingerprint(),
        "implementation" => _workbench_implementation_fingerprint(),
        "baseParams" => collect(Float64, base_params),
        "xMin" => cfg.a_min,
        "xMax" => cfg.a_max,
        "yMin" => cfg.b_min,
        "yMax" => cfg.b_max,
        "aIndex" => cfg.a_index,
        "bIndex" => cfg.b_index,
        "aParam" => String(sys.param_names[cfg.a_index]),
        "bParam" => String(sys.param_names[cfg.b_index]),
        "aLinkedParamIndices" => Int[cfg.a_linked_param_indices...],
        "bLinkedParamIndices" => Int[cfg.b_linked_param_indices...],
        "divergenceBailoutEnabled" => isfinite(cfg.divergence_cutoff),
        "divergenceCutoff" => isfinite(cfg.divergence_cutoff) ? cfg.divergence_cutoff : nothing,
        "initialPoint" => collect(Float64, initial_state),
        "solver" => sys isa ContinuousODE ? _workbench_solver_name(solver) : nothing,
        "reltol" => sys isa ContinuousODE ? reltol : nothing,
        "abstol" => sys isa ContinuousODE ? abstol : nothing,
        "minCrossingTime" => sys isa ContinuousODE ? cfg.min_crossing_time : nothing,
        "lyapunovDiagnosticsVersion" => 1,
        "lyapunovEnabled" => true,
        "lyapunovIterations" => _map_lyapunov_iterations(cfg),
        "requestedLyapunovIterations" => Int(cfg.lyapunov_iterations),
        "lyapunovTransient" => _map_lyapunov_transient(cfg),
        "requestedLyapunovTransient" => isnothing(cfg.lyapunov_transient) ? nothing : Int(cfg.lyapunov_transient),
        "lyapunovPerturbation" => cfg.lyapunov_perturbation,
        "lyapunovNeutralTolerance" => cfg.lyapunov_neutral_tolerance
    )
    requested_grid = _grid_cache_grid(
        x_min=cfg.a_min,
        x_max=cfg.a_max,
        x_steps=cfg.a_steps,
        y_min=cfg.b_min,
        y_max=cfg.b_max,
        y_steps=cfg.b_steps
    )
    return _grid_cache_spec("lyapunov_field", system_key, metadata, requested_grid; enabled=enabled, disabled_reason=disabled_reason)
end

function _basins_grid_cache_spec(sys::DynamicalSystem,
                                 system_key::AbstractString,
                                 system_options::AbstractDict{<:AbstractString, <:Any},
                                 import_source::AbstractDict{<:AbstractString, <:Any},
                                 base_params::AbstractVector,
                                 cfg::BasinsConfig;
                                 run_config::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                 solver=nothing,
                                 reltol::Union{Nothing, Float64}=nothing,
                                 abstol::Union{Nothing, Float64}=nothing)
    file_cache_enabled = _as_bool(get(run_config, "fileCache", true), true)
    grid_cache_requested = _as_bool(get(run_config, "basinsGridCache", true), true)
    disabled_reason = !file_cache_enabled ? "fileCache=false" : (!grid_cache_requested ? "basinsGridCache=false" : nothing)
    enabled = isnothing(disabled_reason)
    ic_template = collect(Float64, _basins_ic_template(sys, cfg))
    metadata = Dict(
        "schema" => _WORKBENCH_GRID_CACHE_SCHEMA,
        "algorithmVersion" => _WORKBENCH_GRID_CACHE_ALGORITHM_VERSION,
        "cacheType" => "grid",
        "analysisType" => "basins",
        "systemKey" => String(system_key),
        "systemName" => sys.name,
        "systemKind" => sys isa ContinuousODE ? "continuous" : "discrete",
        "systemOptions" => _plain(system_options),
        "importSource" => _workbench_import_fingerprint(import_source),
        "runtime" => _workbench_runtime_fingerprint(),
        "implementation" => _workbench_implementation_fingerprint(),
        "baseParams" => collect(Float64, base_params),
        "xMin" => cfg.x_min,
        "xMax" => cfg.x_max,
        "yMin" => cfg.y_min,
        "yMax" => cfg.y_max,
        "fixedBifParam" => cfg.bif_param,
        "paramIndex" => cfg.param_index,
        "xIndex" => cfg.x_index,
        "yIndex" => cfg.y_index,
        "icTemplate" => ic_template,
        "fixedParams" => collect(Float64, cfg.fixed_params),
        "maxPeriod" => cfg.max_period,
        "precision" => cfg.precision,
        "iterations" => cfg.iterations,
        "solver" => sys isa ContinuousODE ? _workbench_solver_name(solver) : nothing,
        "reltol" => sys isa ContinuousODE ? reltol : nothing,
        "abstol" => sys isa ContinuousODE ? abstol : nothing,
        "minCrossingTime" => sys isa ContinuousODE ? cfg.min_crossing_time : nothing
    )
    requested_grid = _grid_cache_grid(
        x_min=cfg.x_min,
        x_max=cfg.x_max,
        x_steps=cfg.x_steps,
        y_min=cfg.y_min,
        y_max=cfg.y_max,
        y_steps=cfg.y_steps
    )
    return _grid_cache_spec("basins", system_key, metadata, requested_grid; enabled=enabled, disabled_reason=disabled_reason)
end

function _brute_force_grid_cache_spec(sys::DynamicalSystem,
                                      system_key::AbstractString,
                                      system_options::AbstractDict{<:AbstractString, <:Any},
                                      import_source::AbstractDict{<:AbstractString, <:Any},
                                      base_params::AbstractVector,
                                      cfg::BruteForceConfig;
                                      run_config::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                      initial_point::Union{Nothing, AbstractVector}=nothing,
                                      amplitude_cutoff::Float64=500.0,
                                      solver=nothing,
                                      reltol::Union{Nothing, Float64}=nothing,
                                      abstol::Union{Nothing, Float64}=nothing)
    file_cache_enabled = _as_bool(get(run_config, "fileCache", true), true)
    grid_cache_requested = _as_bool(get(run_config, "bruteForceGridCache", true), true)
    disabled_reason = !file_cache_enabled ? "fileCache=false" : (!grid_cache_requested ? "bruteForceGridCache=false" : nothing)
    enabled = isnothing(disabled_reason)
    initial_state = _grid_cache_initial_point(sys, initial_point)
    metadata = Dict(
        "schema" => _WORKBENCH_GRID_CACHE_SCHEMA,
        "algorithmVersion" => _WORKBENCH_GRID_CACHE_ALGORITHM_VERSION,
        "cacheType" => "sample",
        "analysisType" => "brute_force",
        "systemKey" => String(system_key),
        "systemName" => sys.name,
        "systemKind" => sys isa ContinuousODE ? "continuous" : "discrete",
        "systemOptions" => _plain(system_options),
        "importSource" => _workbench_import_fingerprint(import_source),
        "runtime" => _workbench_runtime_fingerprint(),
        "implementation" => _workbench_implementation_fingerprint(),
        "baseParams" => collect(Float64, base_params),
        "paramMin" => cfg.param_min,
        "paramMax" => cfg.param_max,
        "paramIndex" => cfg.param_index,
        "paramName" => String(sys.param_names[cfg.param_index]),
        "linkedParamIndices" => Int[cfg.linked_param_indices...],
        "linkedParamNames" => [String(sys.param_names[idx]) for idx in cfg.linked_param_indices],
        "iterations" => cfg.iterations,
        "transient" => cfg.transient,
        "initialPoint" => collect(Float64, initial_state),
        "amplitudeCutoff" => sys isa DiscreteMap ? amplitude_cutoff : nothing,
        "solver" => sys isa ContinuousODE ? _workbench_solver_name(solver) : nothing,
        "reltol" => sys isa ContinuousODE ? reltol : nothing,
        "abstol" => sys isa ContinuousODE ? abstol : nothing,
        "minCrossingTime" => sys isa ContinuousODE ? cfg.min_crossing_time : nothing
    )
    requested_line = _sample_cache_line(
        param_min=cfg.param_min,
        param_max=cfg.param_max,
        param_steps=cfg.param_steps
    )
    return _sample_cache_spec("brute_force", system_key, metadata, requested_line; enabled=enabled, disabled_reason=disabled_reason)
end

function _grid_cached_bifurcation_map(sys::DiscreteMap,
                                      cfg::BifurcationMapConfig,
                                      cache_spec::AbstractDict{<:AbstractString, <:Any};
                                      initial_point::Union{Nothing, AbstractVector}=nothing,
                                      log::Union{Nothing, Function}=nothing)
    requested_grid = cache_spec["requestedGrid"]
    a_vals, b_vals = _grid_cache_values(requested_grid)
    na, nb = length(a_vals), length(b_vals)

    if _map_seed_mode(cfg) != :fixed || _map_multistability_enabled(cfg)
        result, map_diag = _bifurcation_map(sys, cfg; initial_point=initial_point)
        diagnostics = _grid_cache_diagnostics(cache_spec; computed_cells=length(a_vals) * length(b_vals))
        diagnostics["neighborSeed"] = map_diag
        haskey(map_diag, "status") && (diagnostics["status"] = map_diag["status"])
        haskey(map_diag, "switching") && (diagnostics["switching"] = map_diag["switching"])
        haskey(map_diag, "multistability") && (diagnostics["multistability"] = map_diag["multistability"])
        haskey(map_diag, "lyapunov") && (diagnostics["lyapunov"] = map_diag["lyapunov"])
        haskey(map_diag, "adaptiveRefinement") && (diagnostics["adaptiveRefinement"] = map_diag["adaptiveRefinement"])
        _log_grid_cache_summary("2D map", diagnostics; log=log)
        return result, diagnostics
    end

    # Contract D: drive caching through the public sweep. Build a (pre-seeded) cell grid,
    # let `_bifurcation_map` compute only the not-known cells in place, then read it back to store.
    cells = MapCellGrid(na, nb; lyapunov=_map_lyapunov_enabled(cfg))
    reused_cells = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_grid_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            ly = cells.lyapunov
            reused_cells = _apply_grid_cache_entry!(
                cells.periodicity,
                cells.known,
                cached_entry;
                status_codes=cells.status_codes,
                closure_errors=cells.closure_errors,
                closure_candidate_periods=cells.closure_candidate_periods,
                observed_points=cells.observed_points,
                closure_confidence=cells.closure_confidence,
                lyapunov_exponents=isnothing(ly) ? nothing : ly.exponents,
                lyapunov_status_codes=isnothing(ly) ? nothing : ly.status_codes,
                lyapunov_estimation_status_codes=isnothing(ly) ? nothing : ly.estimation_status_codes,
                lyapunov_sample_counts=isnothing(ly) ? nothing : ly.sample_counts
            )
            source_file = cached_entry["file"]
        end
    end

    result, map_diag = _bifurcation_map(sys, cfg; initial_point=initial_point, cells=cells)
    _check_workbench_abort()

    computed_cells = na * nb - reused_cells
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_cells > 0 || !same_file || !isfile(String(stored_file))
            ly = cells.lyapunov
            _store_grid_cache(
                stored_file,
                cache_spec["familyMetadata"],
                requested_grid,
                a_vals,
                b_vals,
                cells.periodicity,
                cells.known;
                status_codes=cells.status_codes,
                closure_errors=cells.closure_errors,
                closure_candidate_periods=cells.closure_candidate_periods,
                observed_points=cells.observed_points,
                closure_confidence=cells.closure_confidence,
                lyapunov_exponents=isnothing(ly) ? nothing : ly.exponents,
                lyapunov_status_codes=isnothing(ly) ? nothing : ly.status_codes,
                lyapunov_estimation_status_codes=isnothing(ly) ? nothing : ly.estimation_status_codes,
                lyapunov_sample_counts=isnothing(ly) ? nothing : ly.sample_counts
            )
        end
    end

    diagnostics = _grid_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_cells=reused_cells, computed_cells=computed_cells)
    diagnostics["neighborSeed"] = map_diag
    haskey(map_diag, "status") && (diagnostics["status"] = map_diag["status"])
    haskey(map_diag, "switching") && (diagnostics["switching"] = map_diag["switching"])
    haskey(map_diag, "multistability") && (diagnostics["multistability"] = map_diag["multistability"])
    haskey(map_diag, "lyapunov") && (diagnostics["lyapunov"] = map_diag["lyapunov"])
    haskey(map_diag, "adaptiveRefinement") && (diagnostics["adaptiveRefinement"] = map_diag["adaptiveRefinement"])
    _log_grid_cache_summary("2D map", diagnostics; log=log)
    return result, diagnostics
end

function _grid_cached_bifurcation_map(sys::ContinuousODE,
                                      cfg::BifurcationMapConfig,
                                      cache_spec::AbstractDict{<:AbstractString, <:Any};
                                      initial_point::Union{Nothing, AbstractVector}=nothing,
                                      solver=Tsit5(),
                                      reltol::Float64=1e-8,
                                      abstol::Float64=1e-8,
                                      log::Union{Nothing, Function}=nothing)
    requested_grid = cache_spec["requestedGrid"]
    a_vals, b_vals = _grid_cache_values(requested_grid)
    na, nb = length(a_vals), length(b_vals)

    if _map_seed_mode(cfg) != :fixed || _map_multistability_enabled(cfg)
        result, map_diag = _bifurcation_map(
            sys,
            cfg;
            initial_point=initial_point,
            solver=solver,
            reltol=reltol,
            abstol=abstol
        )
        diagnostics = _grid_cache_diagnostics(cache_spec; computed_cells=length(a_vals) * length(b_vals))
        diagnostics["neighborSeed"] = map_diag
        haskey(map_diag, "status") && (diagnostics["status"] = map_diag["status"])
        haskey(map_diag, "crossing") && (diagnostics["crossing"] = map_diag["crossing"])
        haskey(map_diag, "multistability") && (diagnostics["multistability"] = map_diag["multistability"])
        haskey(map_diag, "lyapunov") && (diagnostics["lyapunov"] = map_diag["lyapunov"])
        haskey(map_diag, "adaptiveRefinement") && (diagnostics["adaptiveRefinement"] = map_diag["adaptiveRefinement"])
        _log_grid_cache_summary("2D map", diagnostics; log=log)
        return result, diagnostics
    end

    # Contract D: drive caching through the public sweep. Build a (pre-seeded) cell grid,
    # let `_bifurcation_map` compute only the not-known cells in place, then read it back to store.
    cells = MapCellGrid(na, nb; lyapunov=_map_lyapunov_enabled(cfg))
    reused_cells = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_grid_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            ly = cells.lyapunov
            reused_cells = _apply_grid_cache_entry!(
                cells.periodicity,
                cells.known,
                cached_entry;
                status_codes=cells.status_codes,
                closure_errors=cells.closure_errors,
                closure_candidate_periods=cells.closure_candidate_periods,
                observed_points=cells.observed_points,
                closure_confidence=cells.closure_confidence,
                lyapunov_exponents=isnothing(ly) ? nothing : ly.exponents,
                lyapunov_status_codes=isnothing(ly) ? nothing : ly.status_codes,
                lyapunov_estimation_status_codes=isnothing(ly) ? nothing : ly.estimation_status_codes,
                lyapunov_sample_counts=isnothing(ly) ? nothing : ly.sample_counts
            )
            source_file = cached_entry["file"]
        end
    end

    result, map_diag = _bifurcation_map(
        sys,
        cfg;
        initial_point=initial_point,
        solver=solver,
        reltol=reltol,
        abstol=abstol,
        cells=cells
    )
    _check_workbench_abort()

    computed_cells = na * nb - reused_cells
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_cells > 0 || !same_file || !isfile(String(stored_file))
            ly = cells.lyapunov
            _store_grid_cache(
                stored_file,
                cache_spec["familyMetadata"],
                requested_grid,
                a_vals,
                b_vals,
                cells.periodicity,
                cells.known;
                status_codes=cells.status_codes,
                closure_errors=cells.closure_errors,
                closure_candidate_periods=cells.closure_candidate_periods,
                observed_points=cells.observed_points,
                closure_confidence=cells.closure_confidence,
                lyapunov_exponents=isnothing(ly) ? nothing : ly.exponents,
                lyapunov_status_codes=isnothing(ly) ? nothing : ly.status_codes,
                lyapunov_estimation_status_codes=isnothing(ly) ? nothing : ly.estimation_status_codes,
                lyapunov_sample_counts=isnothing(ly) ? nothing : ly.sample_counts
            )
        end
    end

    diagnostics = _grid_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_cells=reused_cells, computed_cells=computed_cells)
    diagnostics["neighborSeed"] = map_diag
    # The per-cell `status`/`crossing` payloads are consumed only by adaptive refinement; omit
    # them from the frontend diagnostics on the lean render path to keep the payload small
    # (test_workbench_cache.jl guards this shape).
    if cfg.adaptive_refinement_enabled
        haskey(map_diag, "status") && (diagnostics["status"] = map_diag["status"])
        haskey(map_diag, "crossing") && (diagnostics["crossing"] = map_diag["crossing"])
        haskey(map_diag, "adaptiveRefinement") && (diagnostics["adaptiveRefinement"] = map_diag["adaptiveRefinement"])
    end
    haskey(map_diag, "multistability") && (diagnostics["multistability"] = map_diag["multistability"])
    haskey(map_diag, "lyapunov") && (diagnostics["lyapunov"] = map_diag["lyapunov"])
    _log_grid_cache_summary("2D map", diagnostics; log=log)
    return result, diagnostics
end

function _grid_cached_lyapunov_field(sys::DiscreteMap,
                                     cfg::BifurcationMapConfig,
                                     cache_spec::AbstractDict{<:AbstractString, <:Any};
                                     initial_point::Union{Nothing, AbstractVector}=nothing,
                                     log::Union{Nothing, Function}=nothing)
    requested_grid = cache_spec["requestedGrid"]
    a_vals, b_vals = _grid_cache_values(requested_grid)
    na, nb = length(a_vals), length(b_vals)
    # Contract D: drive caching through the public `lyapunov_field` sweep. The lyapunov cache has
    # no periodicity layer, so a zero placeholder satisfies the cache store/apply positional arg.
    dummy_periodicity = zeros(Int, na, nb)
    cells = LyapunovCellGrid(na, nb)
    reused_cells = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_grid_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            reused_cells = _apply_grid_cache_entry!(
                dummy_periodicity,
                cells.known,
                cached_entry;
                lyapunov_exponents=cells.exponents,
                lyapunov_status_codes=cells.status_codes,
                lyapunov_estimation_status_codes=cells.estimation_status_codes,
                lyapunov_sample_counts=cells.sample_counts
            )
            source_file = cached_entry["file"]
        end
    end

    result = lyapunov_field(sys, cfg; initial_point=initial_point, cells=cells)
    _check_workbench_abort()

    computed_cells = na * nb - reused_cells
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_cells > 0 || !same_file || !isfile(String(stored_file))
            _store_grid_cache(
                stored_file,
                cache_spec["familyMetadata"],
                requested_grid,
                a_vals,
                b_vals,
                dummy_periodicity,
                cells.known;
                lyapunov_exponents=cells.exponents,
                lyapunov_status_codes=cells.status_codes,
                lyapunov_estimation_status_codes=cells.estimation_status_codes,
                lyapunov_sample_counts=cells.sample_counts
            )
        end
    end

    diagnostics = _grid_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_cells=reused_cells, computed_cells=computed_cells)
    diagnostics["lyapunov"] = _map_lyapunov_diagnostics(cells, cfg, :two_trajectory_direct_map)
    _log_grid_cache_summary("Lyapunov field", diagnostics; log=log)
    return result, diagnostics
end

function _grid_cached_lyapunov_field(sys::ContinuousODE,
                                     cfg::BifurcationMapConfig,
                                     cache_spec::AbstractDict{<:AbstractString, <:Any};
                                     initial_point::Union{Nothing, AbstractVector}=nothing,
                                     solver=Tsit5(),
                                     reltol::Float64=1e-8,
                                     abstol::Float64=1e-8,
                                     log::Union{Nothing, Function}=nothing)
    requested_grid = cache_spec["requestedGrid"]
    a_vals, b_vals = _grid_cache_values(requested_grid)
    na, nb = length(a_vals), length(b_vals)
    # Contract D: drive caching through the public `lyapunov_field` sweep. The lyapunov cache has
    # no periodicity layer, so a zero placeholder satisfies the cache store/apply positional arg.
    dummy_periodicity = zeros(Int, na, nb)
    cells = LyapunovCellGrid(na, nb)
    reused_cells = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_grid_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            reused_cells = _apply_grid_cache_entry!(
                dummy_periodicity,
                cells.known,
                cached_entry;
                lyapunov_exponents=cells.exponents,
                lyapunov_status_codes=cells.status_codes,
                lyapunov_estimation_status_codes=cells.estimation_status_codes,
                lyapunov_sample_counts=cells.sample_counts
            )
            source_file = cached_entry["file"]
        end
    end

    result = lyapunov_field(sys, cfg; initial_point=initial_point, solver=solver, reltol=reltol, abstol=abstol, cells=cells)
    _check_workbench_abort()

    computed_cells = na * nb - reused_cells
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_cells > 0 || !same_file || !isfile(String(stored_file))
            _store_grid_cache(
                stored_file,
                cache_spec["familyMetadata"],
                requested_grid,
                a_vals,
                b_vals,
                dummy_periodicity,
                cells.known;
                lyapunov_exponents=cells.exponents,
                lyapunov_status_codes=cells.status_codes,
                lyapunov_estimation_status_codes=cells.estimation_status_codes,
                lyapunov_sample_counts=cells.sample_counts
            )
        end
    end

    diagnostics = _grid_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_cells=reused_cells, computed_cells=computed_cells)
    diagnostics["lyapunov"] = _map_lyapunov_diagnostics(cells, cfg, :two_trajectory_direct_poincare)
    _log_grid_cache_summary("Lyapunov field", diagnostics; log=log)
    return result, diagnostics
end

function _grid_cached_basins(sys::DiscreteMap,
                             cfg::BasinsConfig,
                             cache_spec::AbstractDict{<:AbstractString, <:Any};
                             log::Union{Nothing, Function}=nothing)
    requested_grid = cache_spec["requestedGrid"]
    x_vals, y_vals = _grid_cache_values(requested_grid)
    nx, ny = length(x_vals), length(y_vals)
    # Contract D: drive caching through the public `basins_of_attraction` sweep.
    cells = BasinsCellGrid(nx, ny)
    reused_cells = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_grid_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            reused_cells = _apply_grid_cache_entry!(cells.periodicity, cells.known, cached_entry)
            source_file = cached_entry["file"]
        end
    end

    result = basins_of_attraction(sys, cfg; cells=cells)

    computed_cells = nx * ny - reused_cells
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_cells > 0 || !same_file || !isfile(String(stored_file))
            _store_grid_cache(stored_file, cache_spec["familyMetadata"], requested_grid, x_vals, y_vals, cells.periodicity, cells.known)
        end
    end

    diagnostics = _grid_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_cells=reused_cells, computed_cells=computed_cells)
    _log_grid_cache_summary("Basins", diagnostics; log=log)
    return result, diagnostics
end

function _grid_cached_basins(sys::ContinuousODE,
                             cfg::BasinsConfig,
                             cache_spec::AbstractDict{<:AbstractString, <:Any};
                             solver=Tsit5(),
                             reltol::Float64=1e-8,
                             abstol::Float64=1e-8,
                             log::Union{Nothing, Function}=nothing)
    requested_grid = cache_spec["requestedGrid"]
    x_vals, y_vals = _grid_cache_values(requested_grid)
    nx, ny = length(x_vals), length(y_vals)
    # Contract D: drive caching through the public `basins_of_attraction` sweep. The basins cache
    # carries only periodicity, so the per-cell Poincaré crossing diagnostics (previously summarised
    # into an unused `crossing` payload) are not collected on this path.
    cells = BasinsCellGrid(nx, ny)
    reused_cells = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_grid_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            reused_cells = _apply_grid_cache_entry!(cells.periodicity, cells.known, cached_entry)
            source_file = cached_entry["file"]
        end
    end

    result = basins_of_attraction(sys, cfg; solver=solver, reltol=reltol, abstol=abstol, cells=cells)

    computed_cells = nx * ny - reused_cells
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_cells > 0 || !same_file || !isfile(String(stored_file))
            _store_grid_cache(stored_file, cache_spec["familyMetadata"], requested_grid, x_vals, y_vals, cells.periodicity, cells.known)
        end
    end

    diagnostics = _grid_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_cells=reused_cells, computed_cells=computed_cells)
    _log_grid_cache_summary("Basins", diagnostics; log=log)
    return result, diagnostics
end

function _assemble_bruteforce_result(param_values::AbstractVector,
                                     point_blocks::AbstractVector{<:AbstractMatrix},
                                     system_name::AbstractString,
                                     param_name::Symbol)
    point_dim = isempty(point_blocks) ? 0 : size(first(point_blocks), 2)
    n_total = sum(size(block, 1) for block in point_blocks)
    flat_params = Vector{Float64}(undef, n_total)
    points_mat = Matrix{Float64}(undef, n_total, point_dim)
    write_idx = 0
    @inbounds for i in eachindex(param_values)
        block = point_blocks[i]
        param_value = Float64(param_values[i])
        for row in 1:size(block, 1)
            write_idx += 1
            flat_params[write_idx] = param_value
            for col in 1:point_dim
                points_mat[write_idx, col] = block[row, col]
            end
        end
    end
    return BruteForceResult(flat_params, points_mat, String(system_name), param_name, now())
end

function _cached_brute_force_diagram(sys::DiscreteMap,
                                     cfg::BruteForceConfig,
                                     cache_spec::AbstractDict{<:AbstractString, <:Any};
                                     initial_point::Union{Nothing, AbstractVector}=nothing,
                                     amplitude_cutoff::Float64=500.0,
                                     log::Union{Nothing, Function}=nothing)
    requested_line = cache_spec["requestedLine"]
    param_values = _sample_cache_values(requested_line)
    point_blocks = [_empty_point_block(sys.dim) for _ in param_values]
    computed_mask = fill(false, length(param_values))
    reused_samples = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_sample_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            reused_samples = _apply_sample_cache_entry!(point_blocks, computed_mask, cached_entry)
            source_file = cached_entry["file"]
        end
    end

    x0 = isnothing(initial_point) ? zeros(SVector{sys.dim, Float64}) : SVector{sys.dim}(initial_point)
    missing = _missing_sample_indices(computed_mask)
    Threads.@threads for offset in eachindex(missing)
        sample_idx = missing[offset]
        param_value = param_values[sample_idx]
        params = _build_params(cfg, param_value)
        sample = _sample_discrete_orbit(
            sys,
            params;
            initial_point=x0,
            iterations=cfg.iterations,
            transient=cfg.transient,
            amplitude_cutoff=amplitude_cutoff
        )
        point_blocks[sample_idx] = _point_block_matrix(sample.points, sys.dim)
    end
    for sample_idx in missing
        computed_mask[sample_idx] = true
    end

    computed_samples = length(missing)
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_samples > 0 || !same_file || !isfile(String(stored_file))
            _store_bruteforce_sample_cache(stored_file, cache_spec["familyMetadata"], requested_line, param_values, point_blocks, computed_mask, sys.dim)
        end
    end

    result = _assemble_bruteforce_result(param_values, point_blocks, sys.name, sys.param_names[cfg.param_index])
    diagnostics = _sample_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_samples=reused_samples, computed_samples=computed_samples)
    _log_grid_cache_summary("Brute-force", diagnostics; log=log)
    return result, diagnostics
end

function _cached_brute_force_diagram(sys::ContinuousODE,
                                     cfg::BruteForceConfig,
                                     cache_spec::AbstractDict{<:AbstractString, <:Any};
                                     initial_point::Union{Nothing, AbstractVector}=nothing,
                                     solver=Tsit5(),
                                     reltol::Float64=1e-8,
                                     abstol::Float64=1e-8,
                                     log::Union{Nothing, Function}=nothing)
    requested_line = cache_spec["requestedLine"]
    param_values = _sample_cache_values(requested_line)
    point_dim = length(sys.section.projection)
    point_blocks = [_empty_point_block(point_dim) for _ in param_values]
    crossing_diagnostics = [Dict{String, Any}() for _ in param_values]
    computed_mask = fill(false, length(param_values))
    reused_samples = 0
    source_file = nothing

    if _as_bool(get(cache_spec, "enabled", false), false)
        cached_entry = _select_sample_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            reused_samples = _apply_sample_cache_entry!(point_blocks, computed_mask, cached_entry)
            source_file = cached_entry["file"]
        end
    end

    u0 = _resolve_initial_state(sys, initial_point)
    crossings = max(cfg.iterations - cfg.transient, 0)
    missing = _missing_sample_indices(computed_mask)
    Threads.@threads for offset in eachindex(missing)
        sample_idx = missing[offset]
        param_value = param_values[sample_idx]
        params = _build_params(cfg, param_value)
        sample = _sample_continuous_poincare_orbit(
            sys,
            params;
            initial_point=u0,
            crossings=crossings,
            transient=cfg.transient,
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            projected=true,
            min_crossing_time=cfg.min_crossing_time
        )
        point_blocks[sample_idx] = _point_block_matrix(sample.points, point_dim)
        crossing_diagnostics[sample_idx] = sample.crossing_diagnostics
    end
    for sample_idx in missing
        computed_mask[sample_idx] = true
    end

    computed_samples = length(missing)
    stored_file = nothing
    if _as_bool(get(cache_spec, "enabled", false), false)
        stored_file = cache_spec["targetFile"]
        same_file = !isnothing(source_file) && normpath(String(source_file)) == normpath(String(stored_file))
        if computed_samples > 0 || !same_file || !isfile(String(stored_file))
            _store_bruteforce_sample_cache(stored_file, cache_spec["familyMetadata"], requested_line, param_values, point_blocks, computed_mask, point_dim)
        end
    end

    result = _assemble_bruteforce_result(param_values, point_blocks, sys.name, sys.param_names[cfg.param_index])
    diagnostics = _sample_cache_diagnostics(cache_spec; source_file=source_file, stored_file=stored_file, reused_samples=reused_samples, computed_samples=computed_samples)
    diagnostics["crossing"] = _poincare_crossing_diagnostics_summary(crossing_diagnostics)
    _log_grid_cache_summary("Brute-force", diagnostics; log=log)
    return result, diagnostics
end

function _remove_files(paths::AbstractVector{<:AbstractString})
    removed = String[]
    for path in paths
        isfile(path) || continue
        rm(path; force=true)
        push!(removed, String(path))
    end
    return removed
end

function _workbench_log_file_lock(file_path::AbstractString)
    normalized_path = normpath(String(file_path))
    return lock(_WORKBENCH_LOG_LOCKS_GUARD) do
        get!(_WORKBENCH_LOG_LOCKS, normalized_path) do
            ReentrantLock()
        end
    end
end

"""
Resolve the long-lived `IOStream` for a log file, creating it on first request.
Holding the handle open removes the open/close syscall pair from every log line
— atlas runs can emit hundreds of messages per session, so the savings add up.
Per-process handle lifetime: closed implicitly at exit; we don't have a session
end-of-life signal that would let us close handles deterministically, and on
the platforms this server targets (macOS, Linux, Docker) an open append handle
neither leaks file system resources visibly nor blocks file moves.
"""
function _workbench_log_handle(file_path::AbstractString)
    normalized_path = normpath(String(file_path))
    return lock(_WORKBENCH_LOG_HANDLES_GUARD) do
        get!(_WORKBENCH_LOG_HANDLES, normalized_path) do
            mkpath(dirname(normalized_path))
            open(normalized_path, "a")
        end
    end
end

function _append_workbench_log(file_path::AbstractString, message::AbstractString)
    isempty(file_path) && return nothing
    io = _workbench_log_handle(file_path)
    # The per-file ReentrantLock still serialises writes to the same file so
    # concurrent log calls can't interleave bytes. `flush(io)` keeps the log
    # tail-able in real time — losing batching, since the development guide flags the
    # per-session log as the authoritative progress trail and the UI relies
    # on it being live.
    lock(_workbench_log_file_lock(file_path)) do
        println(io, "[$(Dates.format(now(), dateformat"HH:MM:SS"))] $(message)")
        flush(io)
    end
    return nothing
end

_workbench_logger(file_path::AbstractString) = message -> _append_workbench_log(file_path, String(message))


function _optional_nonnegative_int(value, field_name::AbstractString="value")
    isnothing(value) && return nothing
    value isa AbstractString && isempty(strip(String(value))) && return nothing
    parsed = try
        _as_int(value)
    catch
        error("$(field_name) must be a non-negative integer, got $(repr(value)).")
    end
    parsed >= 0 || error("$(field_name) must be a non-negative integer, got $(repr(value)).")
    return parsed
end

function _map_seed_mode_from_run_config(run_config::AbstractDict{<:AbstractString, <:Any})
    raw_mode = get(run_config, "mapSeedMode", nothing)
    if !isnothing(raw_mode)
        mode = lowercase(strip(String(raw_mode)))
        mode in ("fixed", "neighbor_full", "neighbor_accelerated") ||
            error("Expected mapSeedMode to be one of fixed, neighbor_full, or neighbor_accelerated; got $(repr(raw_mode)).")
        return mode
    end

    reuse_neighbor_seeds = _as_bool(get(run_config, "mapReuseNeighborSeeds", false), false)
    neighbor_transient = haskey(run_config, "mapNeighborTransient") ? _optional_nonnegative_int(get(run_config, "mapNeighborTransient", nothing), "mapNeighborTransient") : nothing
    !reuse_neighbor_seeds && return "fixed"
    return isnothing(neighbor_transient) ? "neighbor_full" : "neighbor_accelerated"
end

function _map_seed_settings_from_run_config(run_config::AbstractDict{<:AbstractString, <:Any})
    mode = _map_seed_mode_from_run_config(run_config)
    neighbor_transient = haskey(run_config, "mapNeighborTransient") ? _optional_nonnegative_int(get(run_config, "mapNeighborTransient", nothing), "mapNeighborTransient") : nothing
    if mode == "fixed"
        return (map_seed_mode=mode, reuse_neighbor_seeds=false, neighbor_transient=nothing)
    elseif mode == "neighbor_full"
        return (map_seed_mode=mode, reuse_neighbor_seeds=true, neighbor_transient=nothing)
    end

    isnothing(neighbor_transient) && error("mapSeedMode=neighbor_accelerated requires a non-negative mapNeighborTransient.")
    return (map_seed_mode=mode, reuse_neighbor_seeds=true, neighbor_transient=neighbor_transient)
end

function _ode_jacobian_method_from_run_config(run_config::AbstractDict{<:AbstractString, <:Any})
    raw_method = get(run_config, "odeJacobianMethod", "finite_difference")
    method = Symbol(lowercase(strip(String(raw_method))))
    method in (:finite_difference, :variational) ||
        error("Expected odeJacobianMethod to be finite_difference or variational; got $(repr(raw_method)).")
    return method
end


function _as_float_vector_list(value, field_name::AbstractString)
    isnothing(value) && return Vector{Vector{Float64}}()
    if value isa AbstractString
        stripped = strip(value)
        isempty(stripped) && return Vector{Vector{Float64}}()
        return [_as_float_vector(part) for part in split(stripped, ';') if !isempty(strip(String(part)))]
    elseif value isa AbstractVector
        isempty(value) && return Vector{Vector{Float64}}()
        if all(item -> item isa AbstractVector, value)
            return [Float64[_as_float(item) for item in seed] for seed in value]
        elseif all(item -> item isa Real || item isa AbstractString, value)
            return [Float64[_as_float(item) for item in value]]
        end
    end
    error("$(field_name) must be a vector of numeric initial-condition vectors.")
end


_workbench_min_crossing_time(run_config::AbstractDict{<:AbstractString, <:Any}) =
    _as_float(get(run_config, "minCrossingTime", 1e-6), 1e-6)

"""
Resolve the workbench solver key to an OrdinaryDiffEq algorithm.

`"auto"` is the default and uses `AutoTsit5(Rosenbrock23())` — SciML's recommended
default for problems whose stiffness is unknown. It starts with Tsit5 (5th-order
explicit Runge-Kutta) and monitors the Jacobian eigenvalues; when stiffness is
detected, it switches to Rosenbrock23 (a stiff-aware implicit solver), and back
when stiffness relaxes.

This replaces an earlier ε-only heuristic that silently fell through to Tsit5 for
systems without an `ε` parameter — the Colpitts variants (exponential and
dynamic-β) have an exponential BJT collector current that becomes stiff during
conduction, which made Tsit5 grind to a halt against the maxiters ceiling.
The auto-switching wrapper costs about 5–15 % on truly non-stiff problems but
avoids order-of-magnitude slowdowns on the stiff ones, which is the right
trade-off for a "load any system and just run" UI.

Explicit `"tsit5"` and `"rosenbrock23"` keys are kept so a user who knows their
system can pin the algorithm. `base_params` is accepted (and unused) for API
stability against any callers that may want a parameter-aware default later.
"""
# Thin dispatcher over the library's public `select_ode_solver`: ContinuousODE systems pick a solver
# from the key; discrete maps need none. The `base_params` arg is retained for call-site stability
# (the underlying selection is parameter-independent).
_workbench_solver(sys::ContinuousODE, solver_key::String, base_params::Vector{Float64}) = select_ode_solver(solver_key)

_workbench_solver(sys::DiscreteMap, solver_key::String, base_params::Vector{Float64}) = nothing

function _apply_workbench_runtime_overrides!(sys::DynamicalSystem,
                                             base_params::Vector{Float64},
                                             analysis_type::String,
                                             run_config::Dict{String, Any};
                                             log::Union{Nothing, Function}=nothing)
    if analysis_type == "atlas" && sys isa ContinuousODE
        eps_index = findfirst(==(Symbol("ε")), sys.param_names)
        if !isnothing(eps_index) && base_params[eps_index] <= 0.1
            ds = abs(_as_float(get(run_config, "ds", 0.01), 0.01))
            newton_tol = _as_float(get(run_config, "newtonTol", 1e-8), 1e-8)
            newton_max_iter = _as_int(get(run_config, "newtonMaxIter", 30), 30)
            dsmin = _as_float(get(run_config, "dsmin", 1e-6), 1e-6)
            recommended_newton_tol = max(newton_tol, 1e-6)
            recommended_newton_max_iter = max(newton_max_iter, 40)
            recommended_dsmin = max(dsmin, max(1e-6, min(ds / 200, 1e-5)))

            if recommended_newton_tol != newton_tol || recommended_newton_max_iter != newton_max_iter || recommended_dsmin != dsmin
                run_config["newtonTol"] = recommended_newton_tol
                run_config["newtonMaxIter"] = recommended_newton_max_iter
                run_config["dsmin"] = recommended_dsmin
                !isnothing(log) && log("Applied stiff-system continuation overrides for ε=$(round(base_params[eps_index], digits=6)): newtonTol=$(recommended_newton_tol), newtonMaxIter=$(recommended_newton_max_iter), dsmin=$(recommended_dsmin)")
            end
        end
    end
    return run_config
end


function _invoke_constructor(fun::Function, kwargs::AbstractDict{<:AbstractString, <:Any})
    pairs_vec = Pair{Symbol, Any}[Symbol(String(k)) => _plain(v) for (k, v) in pairs(kwargs)]
    return isempty(pairs_vec) ? Base.invokelatest(fun) : Base.invokelatest(fun; pairs_vec...)
end

function _resolve_numeric_system_options(system_options::AbstractDict{<:AbstractString, <:Any}, defaults::AbstractVector{<:Pair})
    resolved = Dict{String, Any}()
    for (key, default) in defaults
        key_string = String(key)
        default_value = Float64(default)
        resolved[key_string] = _as_float(get(system_options, key_string, default_value), default_value)
    end
    return resolved
end

function _imported_system_spec(source::Dict{String, Any}, sys::DynamicalSystem, constructor_kwargs::Dict{String, Any})
    spec_id = get(source, "id", string(uuid4()))
    label = _as_string(get(source, "label", sys.name), sys.name)
    description = _as_string(get(source, "description", "Imported user-defined system."), "Imported user-defined system.")
    provided_docs = _jsonish_dict(get(source, "parameterDocs", Dict{String, Any}()))
    param_docs = Dict{String, Any}()
    for name in sys.param_names
        key = String(name)
        param_docs[key] = get(provided_docs, key, "User-defined parameter $(key).")
    end
    default_supported = sys isa ContinuousODE ? ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"] : ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"]
    supported = String[_as_string(item, "") for item in get(source, "supportedAnalyses", Any[]) if !isempty(strip(_as_string(item, "")))]
    isempty(supported) && (supported = default_supported)
    default_analysis_defaults = Dict(
        "analysisParams" => Dict(String(name) => (sys isa ContinuousODE && length(sys.default_params) >= idx ? sys.default_params[idx] : idx <= length(sys.param_names) ? 0.0 : 0.0) for (idx, name) in enumerate(sys.param_names)),
        "bifurcationParam" => String(first(sys.param_names)),
        "paramMin" => 0.0,
        "paramMax" => 1.0,
        "periods" => [1, 2],
        "skeletonParams" => [0.5],
        "bfSteps" => 120,
        "bfIterations" => 240,
        "bfTransient" => 180,
        "nInitial" => 8,
        "solver" => sys isa ContinuousODE ? "auto" : "auto",
        "ds" => 0.01,
        "dsmax" => 0.05,
        "dsmin" => 1e-6,
        "maxSteps" => 600,
        "newtonTol" => 1e-8,
        "newtonMaxIter" => 30,
        "tol" => 1e-8,
        "maxIter" => 40,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 3,
        "threaded" => Threads.nthreads() > 1,
        "reuseNeighborSeeds" => sys isa ContinuousODE,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.5,
        "searchMin" => fill(-3.0, state_dim(sys)),
        "searchMax" => fill(3.0, state_dim(sys)),
        "skeletonParam" => 0.5,
        "basinsBifParam" => 0.5,
        "basinsMaxPeriod" => 8,
        "basinsPrecision" => 1e-4,
        "gridXMin" => -2.0,
        "gridXMax" => 2.0,
        "gridXSteps" => 40,
        "gridYMin" => -2.0,
        "gridYMax" => 2.0,
        "gridYSteps" => 40,
        "mapAParam" => String(first(sys.param_names)),
        "mapBParam" => length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names)),
        "mapAMin" => 0.0,
        "mapAMax" => 1.0,
        "mapASteps" => 30,
        "mapBMin" => 0.0,
        "mapBMax" => 1.0,
        "mapBSteps" => 30,
        "mapMaxPeriod" => 8,
        "mapPrecision" => 1e-4,
        "mapIterations" => 240,
        "phaseTimeStart" => 0.0,
        "phaseTimeStop" => sys isa ContinuousODE ? sys.tspan_hint : 1.0,
        "phaseTailFraction" => 0.35,
        "phasePoincareCrossings" => 50,
        "phaseMaxSavedPoints" => 5000
    )
    analysis_defaults = _merge_workbench_run_config(default_analysis_defaults, _jsonish_dict(get(source, "analysisDefaults", Dict{String, Any}())))
    spec = Dict(
        "id" => spec_id,
        "label" => label,
        "kind" => sys isa ContinuousODE ? "continuous" : "discrete",
        "description" => description,
        "supportedAnalyses" => supported,
        "constructorOptions" => [Dict("name" => String(k), "label" => String(k), "type" => "float", "default" => _as_float(v), "description" => "Imported constructor keyword $(k).") for (k, v) in pairs(constructor_kwargs) if v isa Number],
        "parameterDocs" => param_docs,
        "analysisDefaults" => analysis_defaults,
        "analysisPresets" => _normalize_analysis_presets(get(source, "analysisPresets", Any[])),
        "importSource" => source
    )
    return only(_apply_workbench_extended_analysis_support!([spec]))
end

"""
Cache key for an imported-system module. Uses absolute path + mtime + size so a
file edit transparently invalidates the cache without us having to compare
content. SHA-of-content would be more robust, but for the typical workflow
(stable system file, repeated imports) mtime+size is enough.
"""
function _imported_module_cache_key(file_path::AbstractString)
    abs_path = abspath(String(file_path))
    isfile(abs_path) || return nothing
    st = stat(abs_path)
    return string(abs_path, "::", round(Int64, st.mtime * 1000), "::", st.size)
end

"""
Get-or-create the cached `Module` for an imported system source file. Compiling
the user file plus the `using DynamicsKit, StaticArrays, DifferentialEquations,
ForwardDiff` line is expensive (100–500 ms on first import). Re-running an
analysis on the same imported system used to pay this cost every time; now it
hits the cache.
"""
function _get_or_load_imported_module(file_path::AbstractString)
    cache_key = _imported_module_cache_key(file_path)
    isnothing(cache_key) && error("Imported system source file not found: $(file_path)")
    return lock(_WORKBENCH_IMPORTED_MODULES_GUARD) do
        if haskey(_WORKBENCH_IMPORTED_MODULES, cache_key)
            return _WORKBENCH_IMPORTED_MODULES[cache_key]
        end
        module_name = Symbol("WorkbenchImport_", replace(string(uuid4()), '-' => '_'))
        import_mod = Module(module_name)
        Core.eval(import_mod, :(using DynamicsKit, StaticArrays, DifferentialEquations, ForwardDiff))
        Base.include(import_mod, file_path)
        cached = (import_mod=import_mod, constructor_cache=Dict{String, Any}())
        _WORKBENCH_IMPORTED_MODULES[cache_key] = cached
        return cached
    end
end

"""
Resolve the constructor function inside the cached imported module, memoising
the symbol lookup so repeated `Core.eval(mod, Symbol(name))` reflection calls
don't repeat.
"""
function _resolve_imported_constructor(file_path::AbstractString, constructor_name::AbstractString)
    cached = _get_or_load_imported_module(file_path)
    return get!(cached.constructor_cache, constructor_name) do
        Core.eval(cached.import_mod, Symbol(constructor_name))
    end
end

function _instantiate_workbench_system(key::String, system_options::AbstractDict{<:AbstractString, <:Any})
    if key == "vilnius"
        b = _as_float(get(system_options, "b", 30.0), 30.0)
        ε = _as_float(get(system_options, "ε", 0.2), 0.2)
        return vilnius_oscillator(b=b, ε=ε), Dict("b" => b, "ε" => ε)
    elseif key == "henon"
        b = _as_float(get(system_options, "b", 0.3), 0.3)
        return henon_map(b=b), Dict("b" => b)
    elseif key == "buck"
        return buck_converter(), Dict{String, Any}()
    elseif key == "buck_voltage_mode"
        resolved = _resolve_numeric_system_options(system_options, [
            "L" => 20e-3,
            "C" => 47e-6,
            "T" => 400e-6,
            "VL" => 3.8,
            "VU" => 8.2
        ])
        return _invoke_constructor(buck_voltage_mode, resolved), resolved
    elseif key == "boost_converter"
        resolved = _resolve_numeric_system_options(system_options, [
            "L" => 1e-3,
            "C" => 12e-6,
            "T" => 100e-6
        ])
        return _invoke_constructor(boost_converter, resolved), resolved
    elseif key == "colpitts_simple"
        resolved = _resolve_numeric_system_options(system_options, [
            "R1" => 425.0,
            "RL" => 33.0,
            "L1" => 80e-6,
            "RON" => 400.0,
            "VTH" => 0.75,
            "V3" => 0.0,
            "tspan_hint" => 0.02
        ])
        return _invoke_constructor(colpitts_simple_oscillator, resolved), resolved
    elseif key == "colpitts_exponential"
        resolved = _resolve_numeric_system_options(system_options, [
            "R1" => 425.0,
            "RL" => 33.0,
            "L1" => 80e-6,
            "IS" => 1e-15,
            "VT" => 26e-3,
            "V3" => 0.0,
            "tspan_hint" => 0.02
        ])
        return _invoke_constructor(colpitts_exponential_oscillator, resolved), resolved
    elseif key == "colpitts_dynamic_beta"
        resolved = _resolve_numeric_system_options(system_options, [
            "R1" => 425.0,
            "RL" => 33.0,
            "L1" => 80e-6,
            "IS" => 1e-15,
            "VT" => 26e-3,
            "V3" => 0.0,
            "beta_a" => 328.82,
            "beta_b" => 0.00025,
            "beta_c" => 0.0034,
            "beta_floor" => 1e-3,
            "tspan_hint" => 0.02
        ])
        return _invoke_constructor(colpitts_dynamic_beta_oscillator, resolved), resolved
    elseif key == "ikeda"
        a = _as_float(get(system_options, "a", 0.4), 0.4)
        b = _as_float(get(system_options, "b", 6.0), 6.0)
        return ikeda_map(a=a, b=b), Dict("a" => a, "b" => b)
    elseif key == "rossler"
        a = _as_float(get(system_options, "a", 0.2), 0.2)
        b = _as_float(get(system_options, "b", 0.2), 0.2)
        c = _as_float(get(system_options, "c", 5.7), 5.7)
        return rossler_oscillator(a=a, b=b, c=c), Dict("a" => a, "b" => b, "c" => c)
    elseif key == "memristive_diode_bridge"
        c = _as_float(get(system_options, "c", 6.02e-6), 6.02e-6)
        k = _as_float(get(system_options, "k", 0.05), 0.05)
        return memristive_diode_bridge(c=c, k=k), Dict("c" => c, "k" => k)
    elseif startswith(key, "imported:")
        spec = _workbench_system_spec(key)
        source = _jsonish_dict(get(spec, "importSource", Dict{String, Any}()))
        file_path = _as_string(get(source, "filePath", ""), "")
        constructor_name = _as_string(get(source, "constructorName", ""), "")
        isempty(file_path) && error("Imported system '$key' is missing its source file path.")
        isempty(constructor_name) && error("Imported system '$key' is missing its constructor name.")
        constructor = _resolve_imported_constructor(file_path, constructor_name)
        kwargs = Dict{String, Any}(_jsonish_dict(get(source, "constructorKwargs", Dict{String, Any}())))
        merge!(kwargs, Dict(String(k) => _plain(v) for (k, v) in pairs(system_options)))
        sys = _invoke_constructor(constructor, kwargs)
        sys isa DynamicalSystem || error("Imported constructor '$constructor_name' did not return a DynamicalSystem.")
        return sys, kwargs
    end
    error("Unsupported workbench system '$key'.")
end

function _resolve_linked_param_indices(sys::DynamicalSystem, run_config::AbstractDict{<:AbstractString, <:Any}, primary_index::Int)
    raw_names = get(run_config, "linkedBifurcationParams", Any[])
    raw_names isa AbstractVector || return Int[]
    linked = Int[]
    for raw_name in raw_names
        name = Symbol(_as_string(raw_name, ""))
        isempty(String(name)) && continue
        idx = findfirst(==(name), sys.param_names)
        isnothing(idx) && continue
        idx == primary_index && continue
        idx in linked || push!(linked, idx)
    end
    return linked
end

function _resolve_named_param_indices(sys::DynamicalSystem, raw_names, excluded::AbstractVector{<:Integer}=Int[])
    raw_names isa AbstractVector || return Int[]
    linked = Int[]
    excluded_set = Set(Int[idx for idx in excluded])
    for raw_name in raw_names
        name = Symbol(_as_string(raw_name, ""))
        isempty(String(name)) && continue
        idx = findfirst(==(name), sys.param_names)
        isnothing(idx) && continue
        idx in excluded_set && continue
        idx in linked || push!(linked, idx)
    end
    return linked
end

function _resolve_map_linked_param_indices(sys::DynamicalSystem,
                                           run_config::AbstractDict{<:AbstractString, <:Any},
                                           key::AbstractString,
                                           primary_index::Int,
                                           other_axis_index::Int)
    _resolve_named_param_indices(sys, get(run_config, String(key), Any[]), [primary_index, other_axis_index])
end

function _axis_sweep_label(sys::DynamicalSystem, primary_index::Int, linked_indices::AbstractVector{<:Integer}=Int[])
    names = String[String(sys.param_names[primary_index])]
    for idx in linked_indices
        1 <= idx <= length(sys.param_names) || continue
        push!(names, String(sys.param_names[idx]))
    end
    return join(names, "=")
end

function _resolve_base_params(sys::DynamicalSystem, raw_params, defaults::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}())
    params = if sys isa ContinuousODE
        copy(sys.default_params)
    else
        Float64[_as_float(get(defaults, String(name), 0.0), 0.0) for name in sys.param_names]
    end

    if raw_params isa AbstractDict
        for (idx, name) in enumerate(sys.param_names)
            key = String(name)
            haskey(raw_params, key) || continue
            params[idx] = _as_float(raw_params[key], params[idx])
        end
    elseif raw_params isa AbstractVector
        incoming = Float64[_as_float(v) for v in raw_params]
        length(incoming) == length(params) && return incoming
    end
    return params
end

function _branch_entry(branch::BranchResult; source::String, notes::Vector{String}=String[], metadata::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}())
    normalized = Dict{String, Any}(String(k) => v for (k, v) in pairs(metadata))
    WorkbenchBranchEntry(string(uuid4()), branch, source, notes, normalized)
end

function _branch_diagnostics(branch::BranchResult, config::Union{Nothing, ContinuationConfig}=nothing)
    points = _branch_points(branch)
    isempty(points) && return Dict(
        "warnings" => ["empty branch"],
        "intervals" => Any[],
        "maxGap" => 0.0,
        "span" => 0.0,
        "pointCount" => 0
    )

    pars = sort(Float64[pt.param for pt in points])
    span = maximum(pars) - minimum(pars)
    gaps = length(pars) >= 2 ? diff(pars) : Float64[]
    max_gap = isempty(gaps) ? 0.0 : maximum(gaps)
    warnings = String[]
    intervals = Dict{String, Any}[]

    if !isnothing(config) && !isempty(gaps)
        # Threshold gates the "real branch jump" warning + the plot's gap-split rendering.
        # PALC's adaptive step grows up to `dsmax`, so basing the threshold on `ds` (the
        # initial step) wrongly classifies every adapted step as a gap. Use `dsmax` and
        # require the gap to be a meaningful multiple of it before declaring a split.
        threshold = max(4.0 * abs(config.dsmax), 8.0 * abs(config.ds))
        for i in eachindex(gaps)
            if gaps[i] > threshold
                push!(warnings, "large parameter gap")
                push!(intervals, Dict("from" => pars[i], "to" => pars[i + 1], "gap" => gaps[i]))
            end
        end
        if span > 0 && span <= 8abs(config.ds) && length(points) <= 160
            push!(warnings, "short branch span")
        end
        if max_gap <= 1.5abs(config.dsmax) && length(points) >= 25
            push!(warnings, "well resolved")
        end
    end

    unique!(warnings)
    return Dict(
        "warnings" => warnings,
        "intervals" => intervals,
        "maxGap" => max_gap,
        "span" => span,
        "pointCount" => length(points)
    )
end

function _branch_numerical_diagnostics(sys::DynamicalSystem,
                                       branch::BranchResult,
                                       base_params::AbstractVector;
                                       linked_param_indices::AbstractVector{<:Integer}=Int[],
                                       diagnostic_max_points::Int=0,
                                       solver=nothing,
                                       reltol::Float64=1e-8,
                                       abstol::Float64=1e-8,
                                       ode_jacobian_method::Symbol=:finite_difference)
    kwargs = sys isa ContinuousODE ? (
        solver=isnothing(solver) ? Tsit5() : solver,
        reltol=reltol,
        abstol=abstol,
        min_crossing_time=1e-6,
        ode_jacobian_method=ode_jacobian_method
    ) : (;)

    return continuation_branch_diagnostics(
        sys,
        branch,
        base_params;
        linked_param_indices=linked_param_indices,
        max_points=diagnostic_max_points,
        kwargs...
    )
end

function _attach_branch_numerics!(diagnostics::Dict{String, Any},
                                  sys::Union{Nothing, DynamicalSystem},
                                  branch::BranchResult,
                                  base_params::Union{Nothing, AbstractVector};
                                  linked_param_indices::AbstractVector{<:Integer}=Int[],
                                   diagnostic_max_points::Int=0,
                                   solver=nothing,
                                   reltol::Float64=1e-8,
                                   abstol::Float64=1e-8,
                                   ode_jacobian_method::Symbol=:finite_difference)
    (isnothing(sys) || isnothing(base_params) || haskey(diagnostics, "numerics")) && return diagnostics

    diagnostics["numerics"] = try
        _branch_numerical_diagnostics(
            sys,
            branch,
            base_params;
            linked_param_indices=linked_param_indices,
            diagnostic_max_points=diagnostic_max_points,
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            ode_jacobian_method=ode_jacobian_method
        )
    catch err
        Dict{String, Any}(
            "version" => 1,
            "status" => "failed",
            "warnings" => ["branch numerical diagnostics failed: $(_continuation_error_message(err))"],
            "pointCount" => length(_branch_points(branch)),
            "evaluatedPointCount" => 0,
            "sampled" => false,
            "evaluatedIndices" => Int[],
            "odeJacobianMethod" => string(ode_jacobian_method)
        )
    end
    return diagnostics
end

function _branch_diagnostic_max_points(sys::DynamicalSystem, run_config::AbstractDict{<:AbstractString, <:Any})
    default_limit = sys isa ContinuousODE ? 128 : 0
    return _as_int(get(run_config, "branchDiagnosticMaxPoints", default_limit), default_limit)
end

function _branch_metadata_with_defaults(branch::BranchResult;
                                        source::String,
                                        parent_branch_id::Union{Nothing, String}=nothing,
                                        snapshot_id::Union{Nothing, String}=nothing,
                                        generation::Int=0,
                                        config::Union{Nothing, ContinuationConfig}=nothing,
                                        metadata::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                        system::Union{Nothing, DynamicalSystem}=nothing,
                                        base_params::Union{Nothing, AbstractVector}=nothing,
                                        linked_param_indices::AbstractVector{<:Integer}=Int[],
                                         diagnostic_max_points::Int=0,
                                         solver=nothing,
                                         reltol::Float64=1e-8,
                                         abstol::Float64=1e-8)
    merged = Dict{String, Any}(String(k) => v for (k, v) in pairs(metadata))
    merged["period"] = branch.period
    merged["source"] = source
    merged["parentBranchId"] = parent_branch_id
    merged["snapshotId"] = snapshot_id
    merged["generation"] = generation
    diagnostics = _jsonish_dict(get(merged, "diagnostics", _branch_diagnostics(branch, config)))
    _attach_branch_numerics!(
        diagnostics,
        system,
        branch,
        base_params;
        linked_param_indices=linked_param_indices,
        diagnostic_max_points=diagnostic_max_points,
        solver=solver,
        reltol=reltol,
        abstol=abstol,
        ode_jacobian_method=isnothing(config) ? :finite_difference : config.ode_jacobian_method
    )
    merged["diagnostics"] = diagnostics
    return merged
end

function _stored_branch_stability_flags(branch::BranchResult)
    [Bool(getproperty(pt, :stable)) for pt in _branch_points(branch)]
end

function _session_branch_stability_flags(session::WorkbenchSession, branch::BranchResult)
    points = _branch_points(branch)
    isempty(points) && return Bool[]
    param_index = something(findfirst(==(branch.param_name), session.system.param_names), 1)
    linked_param_indices = _session_linked_param_indices(session, branch)
    base_params = _resolve_plot_params(session.system, session.base_params)
    map_dim = state_dim(session.system)
    flags = Vector{Bool}(undef, length(points))
    for (idx, pt) in enumerate(points)
        local_params = _inject_param(base_params, param_index, Float64(pt.param), linked_param_indices)
        state = _branch_point_state(pt, map_dim)
        flags[idx] = try
            stable, _ = if session.system isa ContinuousODE
                _map_stability(
                    session.system,
                    state,
                    local_params,
                    max(branch.period, 1);
                    solver=_session_solver(session),
                    reltol=_session_reltol(session),
                    abstol=_session_abstol(session),
                    min_crossing_time=1e-6
                )
            else
                _map_stability(session.system, state, local_params, max(branch.period, 1))
            end
            stable
        catch
            # Keep the workbench responsive for imported/non-smooth systems whose
            # map Jacobian cannot be evaluated, but prefer true multiplier
            # stability whenever it is available.
            Bool(getproperty(pt, :stable))
        end
    end
    return flags
end

function _metadata_branch_stability_flags(metadata::AbstractDict, expected_count::Int)
    diagnostics = get(metadata, "diagnostics", Dict{String, Any}())
    diagnostics isa AbstractDict || return nothing
    numerics = get(diagnostics, "numerics", Dict{String, Any}())
    numerics isa AbstractDict || return nothing
    flags = get(numerics, "stabilityFlags", Any[])
    indices = get(numerics, "evaluatedIndices", Any[])
    length(flags) == expected_count || return nothing
    if length(indices) == expected_count
        Int[_as_int(idx, 0) for idx in indices] == collect(1:expected_count) || return nothing
    end
    return Bool[_as_bool(flag, false) for flag in flags]
end

function _branch_summary(entry::WorkbenchBranchEntry,
                         stability_flags::Vector{Bool}=_stored_branch_stability_flags(entry.branch);
                         params_override::Union{Nothing, Vector{Float64}}=nothing,
                         x_override::Union{Nothing, Vector{Float64}}=nothing)
    points = _branch_points(entry.branch)
    pars = isnothing(params_override) ? Float64[pt.param for pt in points] : params_override
    xs = isnothing(x_override) ? Float64[getproperty(pt, :x1) for pt in points] : x_override
    point_count = isnothing(params_override) ? length(points) : length(params_override)
    normalized_stability_flags = if length(stability_flags) == point_count
        stability_flags
    elseif length(stability_flags) > point_count
        stability_flags[1:point_count]
    else
        vcat(stability_flags, falses(point_count - length(stability_flags)))
    end
    stable_count = count(identity, normalized_stability_flags)
    diagnostics = get(entry.metadata, "diagnostics", Dict{String, Any}())
    numerics = diagnostics isa AbstractDict ? get(diagnostics, "numerics", Dict{String, Any}()) : Dict{String, Any}()
    Dict(
        "id" => entry.id,
        "period" => entry.branch.period,
        "source" => entry.source,
        "pointCount" => point_count,
        "paramMin" => isempty(pars) ? NaN : minimum(pars),
        "paramMax" => isempty(pars) ? NaN : maximum(pars),
        "paramMid" => isempty(pars) ? NaN : (minimum(pars) + maximum(pars)) / 2,
        "xMin" => isempty(xs) ? NaN : minimum(xs),
        "xMax" => isempty(xs) ? NaN : maximum(xs),
        "stableCount" => stable_count,
        "unstableCount" => max(point_count - stable_count, 0),
        "maxResidualNorm" => numerics isa AbstractDict ? get(numerics, "maxResidualNorm", nothing) : nothing,
        "medianResidualNorm" => numerics isa AbstractDict ? get(numerics, "medianResidualNorm", nothing) : nothing,
        "maxMultiplierModulus" => numerics isa AbstractDict ? get(numerics, "maxMultiplierModulus", nothing) : nothing,
        "notes" => copy(entry.notes),
        "parentBranchId" => get(entry.metadata, "parentBranchId", nothing),
        "generation" => get(entry.metadata, "generation", 0),
        "diagnostics" => diagnostics,
        "snapshotId" => get(entry.metadata, "snapshotId", nothing)
    )
end

function _branch_summary(session::WorkbenchSession, entry::WorkbenchBranchEntry)
    traces = _session_branch_phase_payloads_cached(session, entry)
    stability_flags = isempty(traces) ? Bool[] : collect(Bool, traces[1].stable)
    params_override = isempty(traces) ? Float64[] : collect(Float64, traces[1].params)
    x_override = isempty(traces) ? Float64[] : collect(Float64, traces[1].states[1])
    return _branch_summary(entry, stability_flags; params_override=params_override, x_override=x_override)
end

_state_axis_labels(dim::Int) = [String(Symbol(:x, i)) for i in 1:dim]

function _phase_state_symbols(sys::ContinuousODE)
    if occursin("Colpitts", sys.name) && sys.dim == 3
        return [Symbol("V_C1"), Symbol("V_C2"), Symbol("I_L")]
    end
    return _default_state_names(sys.dim)
end

_phase_state_labels(sys::ContinuousODE) = String.(_phase_state_symbols(sys))

function _matrix_column_values(mat::AbstractMatrix{<:Real}, idx::Int)
    1 <= idx <= size(mat, 2) || return Float64[]
    return Float64[mat[:, idx]...]
end

_matrix_row_payload(mat::AbstractMatrix{<:Real}) = [collect(row) for row in eachrow(mat)]

function _transposed_matrix_row_payload(value)
    if value isa AbstractMatrix{<:Real}
        return _matrix_row_payload(value')
    elseif value isa AbstractVector
        rows = [row for row in value if row isa AbstractVector]
        length(rows) == length(value) || return nothing
        isempty(rows) && return Any[]
        width = length(first(rows))
        all(length(row) == width for row in rows) || return nothing
        return [[row[j] for row in rows] for j in 1:width]
    end
    return nothing
end

function _map_status_plot_summary(status_diag)
    status_diag isa AbstractDict || return nothing
    summary = Dict{String, Any}(
        "statusCounts" => _plain(get(status_diag, "statusCounts", Dict{String, Any}())),
        "statusLabels" => _plain(get(status_diag, "statusLabels", Dict{String, Any}())),
        "minClosureError" => get(status_diag, "minClosureError", nothing),
        "maxClosureError" => get(status_diag, "maxClosureError", nothing),
        "minClosureConfidence" => get(status_diag, "minClosureConfidence", nothing),
        "maxClosureConfidence" => get(status_diag, "maxClosureConfidence", nothing)
    )
    status_z = _transposed_matrix_row_payload(get(status_diag, "statusCodes", nothing))
    isnothing(status_z) || (summary["statusZ"] = status_z)
    return summary
end

function _map_lyapunov_plot_summary(lyapunov_diag)
    lyapunov_diag isa AbstractDict || return nothing
    summary = Dict{String, Any}(
        "statusCounts" => _plain(get(lyapunov_diag, "statusCounts", Dict{String, Any}())),
        "statusLabels" => _plain(get(lyapunov_diag, "statusLabels", Dict{String, Any}())),
        "estimationStatusCounts" => _plain(get(lyapunov_diag, "estimationStatusCounts", Dict{String, Any}())),
        "minExponent" => get(lyapunov_diag, "minExponent", nothing),
        "maxExponent" => get(lyapunov_diag, "maxExponent", nothing),
        "neutralTolerance" => get(lyapunov_diag, "neutralTolerance", nothing)
    )
    exponent_z = _transposed_matrix_row_payload(get(lyapunov_diag, "exponents", nothing))
    status_z = _transposed_matrix_row_payload(get(lyapunov_diag, "statusCodes", nothing))
    isnothing(exponent_z) || (summary["exponentZ"] = exponent_z)
    isnothing(status_z) || (summary["statusZ"] = status_z)
    return summary
end

function _map_adaptive_plot_summary(adaptive_diag)
    adaptive_diag isa AbstractDict || return nothing
    _as_bool(get(adaptive_diag, "enabled", false), false) || return nothing
    return Dict{String, Any}(
        "enabled" => true,
        "maxDepth" => _as_int(get(adaptive_diag, "maxDepth", 0), 0),
        "budget" => _as_int(get(adaptive_diag, "budget", 0), 0),
        "requestedBudget" => get(adaptive_diag, "requestedBudget", nothing),
        "automaticBudget" => _as_bool(get(adaptive_diag, "automaticBudget", false), false),
        "baseCellCount" => _as_int(get(adaptive_diag, "baseCellCount", 0), 0),
        "flaggedBaseCells" => _as_int(get(adaptive_diag, "flaggedBaseCells", 0), 0),
        "refinedCellCount" => _as_int(get(adaptive_diag, "refinedCellCount", 0), 0),
        "sampleCount" => _as_int(get(adaptive_diag, "sampleCount", 0), 0),
        "budgetExhausted" => _as_bool(get(adaptive_diag, "budgetExhausted", false), false),
        "points" => _plain(get(adaptive_diag, "points", Any[])),
        "cells" => _plain(get(adaptive_diag, "cells", Any[]))
    )
end

function _point_data_payload(params::AbstractVector{<:Real}, points::AbstractMatrix{<:Real})
    payload = Dict{String, Any}(
        "param" => Float64[params...],
        "pointIndex" => collect(1:length(params))
    )
    for idx in 1:size(points, 2)
        payload[String(Symbol(:x, idx))] = Float64[points[:, idx]...]
    end
    return payload
end

function _phase_point_data_payload(result::PhasePortraitResult)
    n_points = length(result.t)
    labels = String.(result.state_names)
    payload = Dict{String, Any}(
        "t" => copy(result.t),
        "pointIndex" => collect(1:n_points)
    )
    for (idx, label) in enumerate(labels)
        payload[label] = _matrix_column_values(result.trajectory, idx)
    end
    return payload
end

function _lyapunov_point_data_payload(result::LyapunovDiagramResult)
    stability_codes = Int[
        (status == :ok && isfinite(exponent) && exponent > result.neutral_tolerance) ? 0 : 1
        for (exponent, status) in zip(result.exponents, result.estimation_statuses)
    ]
    classification_labels = String[String(item) for item in result.classifications]
    estimation_labels = String[String(item) for item in result.estimation_statuses]
    classification_codes = Int[
        item == :periodic ? 1 :
        item == :quasiperiodic_neutral_candidate ? 2 :
        item == :chaotic_candidate ? 3 : 0
        for item in result.classifications
    ]
    estimation_codes = Int[
        item == :ok ? 1 :
        item == :collapsed ? 2 :
        item == :diverged ? 3 :
        item == :integration_failed ? 4 : 0
        for item in result.estimation_statuses
    ]
    return Dict(
        "param" => copy(result.params),
        "exponent" => copy(result.exponents),
        "sampleCount" => copy(result.sample_counts),
        "classification" => classification_labels,
        "classificationCode" => classification_codes,
        "estimationStatus" => estimation_labels,
        "estimationStatusCode" => estimation_codes,
        "stabilityCode" => stability_codes,
        "pointIndex" => collect(1:length(result.params))
    )
end

function _skeleton_point_data_payload(skeleton)
    isempty(skeleton) && return Dict("period" => Int[], "pointIndex" => Int[], "stabilityCode" => Int[])
    max_dim = maximum(length(item["point"]) for item in skeleton)
    payload = Dict{String, Any}(
        "period" => Int[item["period"] for item in skeleton],
        "pointIndex" => collect(1:length(skeleton)),
        "stabilityCode" => Int[item["stable"] ? 1 : 0 for item in skeleton]
    )
    for idx in 1:max_dim
        payload[String(Symbol(:x, idx))] = Float64[idx <= length(item["point"]) ? item["point"][idx] : NaN for item in skeleton]
    end
    return payload
end

function _session_branch_phase_payloads(session::WorkbenchSession, br::BranchResult;
                                        stability_flags::Union{Nothing, Vector{Bool}}=nothing)
    branch_points = _branch_points(br)
    pars = Float64[pt.param for pt in branch_points]
    stab = !isnothing(stability_flags) && length(stability_flags) == length(branch_points) ?
        stability_flags :
        _session_branch_stability_flags(session, br)
    period = max(br.period, 1)

    if session.system isa ContinuousODE
        proj_dim = state_dim(session.system)
        labels = _state_axis_labels(proj_dim)
        phase_states = [[Float64[] for _ in 1:proj_dim] for _ in 1:period]
        base_params = session.base_params
        param_index = something(findfirst(==(br.param_name), session.system.param_names), 1)
        linked_param_indices = _session_linked_param_indices(session, br)
        solver = _session_solver(session)
        reltol = _session_reltol(session)
        abstol = _session_abstol(session)
        orbit = [Vector{Float64}(undef, proj_dim) for _ in 1:period]
        previous_orbit = [Vector{Float64}(undef, proj_dim) for _ in 1:period]
        has_previous = false

        for pt in branch_points
            local_params = _inject_param(base_params, param_index, pt.param, linked_param_indices)
            current = _branch_point_state(pt, proj_dim)
            valid = true
            for phase in 1:period
                if valid
                    orbit[phase] .= current
                else
                    fill!(orbit[phase], NaN)
                end
                if phase < br.period && valid
                    current, valid = _poincare_projected(
                        session.system,
                        current,
                        local_params;
                        period=1,
                        solver=solver,
                        reltol=reltol,
                        abstol=abstol,
                        min_crossing_time=1e-6
                    )
                end
            end

            shift = _orbit_phase_alignment_shift(has_previous ? previous_orbit : nothing, orbit)
            for phase in 1:period
                aligned_phase = mod1(phase + shift, period)
                for orbital in 1:proj_dim
                    push!(phase_states[phase][orbital], orbit[aligned_phase][orbital])
                end
                previous_orbit[phase] .= orbit[aligned_phase]
            end
            has_previous = true
        end

        return [(params=pars,
                 stable=stab,
                 states=phase_states[phase],
                 labels=labels,
                 breaks=_phase_jump_break_indices(phase_states[phase])) for phase in 1:period]
    end

    dim = session.system.dim
    labels = _state_axis_labels(dim)
    phase_states = [[Float64[] for _ in 1:dim] for _ in 1:period]
    base_params = _resolve_plot_params(session.system, session.base_params)
    param_index = something(findfirst(==(br.param_name), session.system.param_names), 1)
    linked_param_indices = _session_linked_param_indices(session, br)
    orbit = [Vector{Float64}(undef, dim) for _ in 1:period]
    previous_orbit = [Vector{Float64}(undef, dim) for _ in 1:period]
    has_previous = false

    for pt in branch_points
        local_params = _inject_param(base_params, param_index, pt.param, linked_param_indices)
        current = _branch_point_state(pt, dim)
        for phase in 1:period
            orbit[phase] .= current
            phase < br.period && (current = Array(session.system.f(SVector{dim}(current), local_params)))
        end

        shift = _orbit_phase_alignment_shift(has_previous ? previous_orbit : nothing, orbit)
        for phase in 1:period
            aligned_phase = mod1(phase + shift, period)
            for orbital in 1:dim
                push!(phase_states[phase][orbital], orbit[aligned_phase][orbital])
            end
            previous_orbit[phase] .= orbit[aligned_phase]
        end
        has_previous = true
    end

    return [(params=pars,
             stable=stab,
             states=phase_states[phase],
             labels=labels,
             breaks=_phase_jump_break_indices(phase_states[phase])) for phase in 1:period]
end

_session_plot_max_trace_points(session::WorkbenchSession) = max(0, _as_int(get(session.run_config, "plotMaxTracePoints", 4000), 4000))

function _trace_extrema_indices(values::AbstractVector{<:Real}, indices::AbstractVector{<:Integer})
    isempty(indices) && return Int[]
    finite_indices = Int[Int(idx) for idx in indices if isfinite(Float64(values[idx]))]
    isempty(finite_indices) && return Int[]
    finite_values = Float64[values[idx] for idx in finite_indices]
    return unique(Int[finite_indices[argmin(finite_values)], finite_indices[argmax(finite_values)]])
end

function _trace_special_anchor_indices(entry::WorkbenchBranchEntry,
                                       indices::AbstractVector{<:Integer},
                                       params::AbstractVector{<:Real};
                                       param_tol::Float64=1e-8)
    isempty(indices) && return Int[]
    branch_payload = entry.branch.branch
    hasproperty(branch_payload, :specialpoint) || return Int[]
    specials = getproperty(branch_payload, :specialpoint)
    isempty(specials) && return Int[]

    run_min = Inf
    run_max = -Inf
    for idx in indices
        param_value = Float64(params[idx])
        run_min = min(run_min, param_value)
        run_max = max(run_max, param_value)
    end

    anchors = Int[]
    for point in specials
        hasproperty(point, :param) || continue
        special_param = Float64(getproperty(point, :param))
        run_min - param_tol <= special_param <= run_max + param_tol || continue

        best_idx = Int(first(indices))
        best_dist = abs(Float64(params[best_idx]) - special_param)
        for raw_idx in Iterators.drop(indices, 1)
            idx = Int(raw_idx)
            dist = abs(Float64(params[idx]) - special_param)
            if dist < best_dist
                best_dist = dist
                best_idx = idx
            end
        end
        push!(anchors, best_idx)
    end
    return unique(anchors)
end

function _trace_preserved_indices(raw_trace, indices::AbstractVector{<:Integer}, entry::WorkbenchBranchEntry)
    isempty(indices) && return Int[]
    preserved = Int[Int(first(indices)), Int(last(indices))]
    append!(preserved, _trace_extrema_indices(raw_trace.params, indices))
    for values in raw_trace.states
        append!(preserved, _trace_extrema_indices(values, indices))
    end
    append!(preserved, _trace_special_anchor_indices(entry, indices, raw_trace.params))
    return sort!(unique(preserved))
end

function _decimated_trace_indices(raw_trace, indices::AbstractVector{<:Integer}, entry::WorkbenchBranchEntry;
                                  max_points::Int=0)
    point_count = length(indices)
    max_points <= 0 && return collect(Int, indices), false, point_count
    point_count <= max_points && return collect(Int, indices), false, point_count

    preserved = _trace_preserved_indices(raw_trace, indices, entry)
    length(preserved) >= point_count && return collect(Int, indices), false, point_count
    length(preserved) >= max_points && return preserved, true, point_count

    selected = Set{Int}(preserved)
    sample_count = max(max_points - length(preserved), 0)
    if sample_count > 0
        sample_positions = sample_count == 1 ? [cld(point_count, 2)] : unique(round.(Int, range(1, point_count; length=sample_count)))
        for pos in sample_positions
            push!(selected, indices[pos])
        end
    end

    selected_indices = sort!(collect(selected))
    if length(selected_indices) < max_points
        for idx in indices
            idx in selected && continue
            push!(selected_indices, Int(idx))
            length(selected_indices) >= max_points && break
        end
        sort!(selected_indices)
    end

    return selected_indices, length(selected_indices) < point_count, point_count
end

_trace_column_ref(entry::WorkbenchBranchEntry, phase::Int) = "$(entry.id):$(phase)"

function _trace_phase_payload(raw_trace, entry::WorkbenchBranchEntry;
                              gap_threshold::Float64,
                              max_points::Int,
                              period::Int,
                              regime::Int,
                              phase::Int)
    primary_values = raw_trace.states[1]
    stable_idx = [i for i in eachindex(primary_values) if raw_trace.stable[i] && isfinite(primary_values[i])]
    unstable_idx = [i for i in eachindex(primary_values) if !raw_trace.stable[i] && isfinite(primary_values[i])]
    breaks = _trace_breaks(raw_trace)

    pieces = Tuple{String, Vector{Int}, Bool, Int}[]
    for run in _trace_gap_segment_runs(stable_idx, raw_trace.params; gap_threshold=gap_threshold, break_after=breaks)
        selected, decimated, original_count = _decimated_trace_indices(raw_trace, run, entry; max_points=max_points)
        push!(pieces, ("stable", selected, decimated, original_count))
    end
    for run in _trace_gap_segment_runs(unstable_idx, raw_trace.params; gap_threshold=gap_threshold, break_after=breaks)
        selected, decimated, original_count = _decimated_trace_indices(raw_trace, run, entry; max_points=max_points)
        push!(pieces, ("unstable", selected, decimated, original_count))
    end

    union_set = Set{Int}()
    for (_, selected, _, _) in pieces
        for idx in selected
            push!(union_set, idx)
        end
    end
    union_indices = sort!(collect(union_set))

    column_ref = _trace_column_ref(entry, phase)
    sliced_column = Dict{String, Any}(
        "param" => Float64[Float64(raw_trace.params[idx]) for idx in union_indices],
        "pointIndex" => copy(union_indices)
    )
    for (label, values) in zip(raw_trace.labels, raw_trace.states)
        sliced_column[label] = Float64[Float64(values[idx]) for idx in union_indices]
    end

    position_of = Dict{Int, Int}()
    sizehint!(position_of, length(union_indices))
    for (pos, idx) in enumerate(union_indices)
        position_of[idx] = pos
    end

    available_props = ["param", raw_trace.labels..., "period", "phase", "regime", "stabilityCode", "pointIndex"]
    diagnostics = get(entry.metadata, "diagnostics", Dict{String, Any}())
    run_payloads = Dict{String, Any}[]
    sizehint!(run_payloads, length(pieces))
    for (stability, selected, decimated, original_count) in pieces
        remapped = Int[position_of[idx] for idx in selected]
        push!(run_payloads, Dict{String, Any}(
            "branchId" => entry.id,
            "period" => period,
            "regime" => regime,
            "phase" => phase,
            "stability" => stability,
            "source" => entry.source,
            "columnRef" => column_ref,
            "columnIndices" => remapped,
            "availableProperties" => available_props,
            "diagnostics" => diagnostics,
            "decimated" => decimated,
            "pointCount" => length(remapped),
            "originalPointCount" => original_count
        ))
    end

    return column_ref, sliced_column, run_payloads
end

_session_solver_key(session::WorkbenchSession) = _as_string(get(session.run_config, "solver", "auto"), "auto")
_session_reltol(session::WorkbenchSession) = _as_float(get(session.run_config, "reltol", 1e-8), 1e-8)
_session_abstol(session::WorkbenchSession) = _as_float(get(session.run_config, "abstol", 1e-8), 1e-8)

function _session_linked_param_indices(session::WorkbenchSession, br::BranchResult)
    primary_index = something(findfirst(==(br.param_name), session.system.param_names), 1)
    return _resolve_linked_param_indices(session.system, session.run_config, primary_index)
end

function _session_solver(session::WorkbenchSession)
    _workbench_solver(session.system, _session_solver_key(session), session.base_params)
end

"""
Drop any stretch of `branch` that has run onto a lower-period orbit (a period-`N`
continuation is a `Pᴺ` fixed-point curve, which also passes through every
period-`d | N` orbit; without trimming, an extended/discovered high-period branch
can span far past its real window and overlay the genuine lower-period branches
with a mislabelled period). Returns the original branch when nothing needs
trimming and `nothing` when no genuine period-`N` point survives.
"""
function _trim_entry_to_period(session::WorkbenchSession, branch::BranchResult)
    linked = _session_linked_param_indices(session, branch)
    if session.system isa ContinuousODE
        return _trim_branch_to_period(session.system, branch, session.base_params, linked;
                                      solver=_session_solver(session),
                                      reltol=_session_reltol(session),
                                      abstol=_session_abstol(session))
    end
    return _trim_branch_to_period(session.system, branch, session.base_params, linked)
end

function _session_branch_traces(session::WorkbenchSession, br::BranchResult)
    if session.system isa ContinuousODE
        return _branch_plot_traces(
            session.system,
            br;
            orbital=1,
            params=session.base_params,
            linked_param_indices=_session_linked_param_indices(session, br),
            solver=_session_solver(session),
            reltol=_session_reltol(session),
            abstol=_session_abstol(session),
            min_crossing_time=1e-6
        )
    end
    return _branch_plot_traces(session.system, br; orbital=1, params=session.base_params, linked_param_indices=_session_linked_param_indices(session, br))
end

function _session_phase_config_hash(session::WorkbenchSession)
    # Hash only the inputs that physically change the orbit positions: the
    # parameter vector and the linked-parameter declaration. Solver choice and
    # reltol/abstol affect *precision* of the computed orbit, not the orbit
    # itself, so toggling between Tsit5 / Rosenbrock23 (or relaxing
    # tolerances) shouldn't invalidate phase-payload caches — earlier
    # revisions did include them, which forced a full recompute (period ×
    # n_branch_points ODE solves; tens of seconds on atlas sessions) on
    # every solver toggle.
    hash((
        session.base_params,
        get(session.run_config, "linkedBifurcationParams", Any[])
    ))
end

function _session_branch_phase_payloads_cached(session::WorkbenchSession, entry::WorkbenchBranchEntry)
    key = (entry.id, _session_phase_config_hash(session))
    # Double-checked locking: read under the lock once, compute outside the
    # lock so other sessions/branches don't serialise on a slow ODE solve,
    # then take the lock again to install. Previously this path acquired
    # the cache lock three times per call (fetch session dict, read value,
    # insert on miss).
    cached = lock(_WORKBENCH_TRACE_CACHE_LOCK) do
        cache = get!(_WORKBENCH_TRACE_CACHE, session.id) do
            Dict{Tuple{String, UInt64}, Vector}()
        end
        get(cache, key, nothing)
    end
    isnothing(cached) || return cached
    display_branch = try
        trimmed = _trim_entry_to_period(session, entry.branch)
        isnothing(trimmed) ? entry.branch : trimmed
    catch
        entry.branch
    end
    stored_stability = _metadata_branch_stability_flags(entry.metadata, length(_branch_points(display_branch)))
    result = _session_branch_phase_payloads(
        session,
        display_branch;
        stability_flags=isnothing(stored_stability) ? nothing : stored_stability
    )
    return lock(_WORKBENCH_TRACE_CACHE_LOCK) do
        cache = get!(_WORKBENCH_TRACE_CACHE, session.id) do
            Dict{Tuple{String, UInt64}, Vector}()
        end
        get!(cache, key, result)
    end
end

function _prune_session_trace_cache!(session::WorkbenchSession)
    lock(_WORKBENCH_TRACE_CACHE_LOCK) do
        cache = get(_WORKBENCH_TRACE_CACHE, session.id, nothing)
        isnothing(cache) && return
        active_ids = Set{String}()
        if !isnothing(session.current_snapshot)
            for entry in session.current_snapshot.branches
                push!(active_ids, entry.id)
            end
        end
        if !isnothing(session.preview_snapshot)
            for entry in session.preview_snapshot.branches
                push!(active_ids, entry.id)
            end
        end
        for key in collect(keys(cache))
            key[1] in active_ids || delete!(cache, key)
        end
    end
end

function _discard_session_trace_cache!(session_id::String)
    lock(_WORKBENCH_TRACE_CACHE_LOCK) do
        delete!(_WORKBENCH_TRACE_CACHE, session_id)
    end
end

"""
Defensive cap on the number of segment runs produced for a single (phase ×
stability) trace. When stability flickers point-by-point along a noisy fold
region — a common pattern in continuation results near saddle-nodes —
`indices` becomes [1, 3, 5, …], every step is index-non-consecutive, and the
naive split produces N/2 single-point segments per trace. Multiplied by
phases × stabilities × snapshots × branches, this explodes the Plotly trace
count into the tens of thousands and locks up the browser.

If we exceed the cap we keep the `_TRACE_GAP_MAX_SEGMENTS` longest runs and
drop the rest. Long runs carry the most visible structure; sub-noise tails are
the part the user can least afford to wait for.
"""
const _TRACE_GAP_MAX_SEGMENTS = 64

function _trace_gap_segment_runs(indices::AbstractVector{<:Integer},
                                 params::AbstractVector{<:Real};
                                 gap_threshold::Float64=Inf,
                                 break_after::AbstractSet{<:Integer}=Set{Int}(),
                                 max_segments::Int=_TRACE_GAP_MAX_SEGMENTS)
    isempty(indices) && return Vector{Int}[]
    runs = Vector{Int}[]
    first_idx = Int(first(indices))
    current = [first_idx]
    previous = first_idx
    for raw_idx in Iterators.drop(indices, 1)
        idx = Int(raw_idx)
        gap = abs(Float64(params[idx]) - Float64(params[previous]))
        # Split on three kinds of boundary, with index-non-consecutivity included.
        # The non-consecutive split is load-bearing for phase-aligned visualisation:
        # `_session_branch_phase_payloads` rotates each branch point's orbit into
        # `phase_states[phase]` via a per-point alignment shift, and that shift can
        # legitimately change between two stable indices that aren't contiguous in
        # the source array — the phase-jump detector catches *most* of those, but
        # not all. Keeping `idx != previous + 1` makes the per-run data
        # phase-consistent without having to rely on the detector being perfect.
        # Per-trace explosion (e.g. rapid stability flicker producing 1-point
        # segments) is now bounded by the frontend coalesce (one Plotly trace per
        # (layer, branchId, phase, stability)) and the max_segments cap below.
        if idx != previous + 1 || gap > gap_threshold || previous in break_after
            push!(runs, current)
            current = Int[]
        end
        push!(current, idx)
        previous = idx
    end
    !isempty(current) && push!(runs, current)

    if length(runs) > max_segments
        # Keep the longest `max_segments` runs while preserving original order.
        # Single-point flicker segments (length 1) get dropped first.
        ordered = sort(collect(enumerate(runs)); by=p -> length(p[2]), rev=true)
        kept = ordered[1:max_segments]
        sort!(kept; by=p -> p[1])
        return [p[2] for p in kept]
    end

    return runs
end

function _snapshot_trace_payload(session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    period_counters = Dict{Int, Int}()
    payload = Dict{String, Any}[]
    trace_columns = Dict{String, Any}()
    cont_config = get(session.data, "cont_config", nothing)
    # Match the gap heuristic used by `_branch_diagnostics`: PALC's adaptive step grows
    # toward `dsmax`, so the threshold must be scaled to `dsmax` (not `ds`) — otherwise
    # every adapted PALC step gets misclassified as a branch break and the line is
    # fragmented into a noisy scatter.
    gap_threshold = cont_config isa ContinuationConfig ?
        max(4.0 * abs(cont_config.dsmax), 8.0 * abs(cont_config.ds)) : Inf
    max_trace_points = _session_plot_max_trace_points(session)

    for entry in snapshot.branches
        br = entry.branch
        period_counters[br.period] = get(period_counters, br.period, 0) + 1
        regime = period_counters[br.period]
        traces = _session_branch_phase_payloads_cached(session, entry)
        for (phase, trace) in enumerate(traces)
            column_ref, sliced_column, run_payloads = _trace_phase_payload(
                trace, entry;
                gap_threshold=gap_threshold,
                max_points=max_trace_points,
                period=br.period,
                regime=regime,
                phase=phase
            )
            trace_columns[column_ref] = sliced_column
            append!(payload, run_payloads)
        end
    end

    return payload, trace_columns
end

function _lazy_history_metadata(snapshot::WorkbenchSnapshot)
    isempty(snapshot.refinement_summary) && return nothing
    first_entry = snapshot.refinement_summary[1]
    haskey(first_entry, "__lazy__") || return nothing
    return first_entry["__lazy__"]
end

function _snapshot_summary(snapshot::WorkbenchSnapshot)
    lazy_meta = _lazy_history_metadata(snapshot)
    branch_count = isnothing(lazy_meta) ? length(snapshot.branches) :
        _as_int(get(lazy_meta, "branchCount", length(snapshot.branches)), length(snapshot.branches))
    Dict(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => string(snapshot.created_at),
        "branchCount" => branch_count
    )
end

function _snapshot_metadata_payload(session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    Dict{String, Any}(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => string(snapshot.created_at),
        "branches" => [_branch_summary(session, entry) for entry in snapshot.branches],
        "refinementSummary" => copy(snapshot.refinement_summary)
    )
end

function _omitted_snapshot_payload(snapshot::WorkbenchSnapshot)
    Dict{String, Any}(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => string(snapshot.created_at),
        "omitted" => true
    )
end

# Bifurcation special points (Hopf, fold, period-doubling, branch points,
# Neimark–Sacker) detected by BifurcationKit during continuation. Each point is
# anchored to the nearest sampled branch coordinate by parameter value so the
# marker lies on the rendered branch. The frontend maps the `type` string to a
# symbol/label (see special-points.ts). Non-bifurcation tags ("none",
# non-determined) are skipped.
function _sorted_param_lookup(params::AbstractVector)
    isempty(params) && return Float64[], Int[]
    sorted_order = sortperm(1:length(params); by=i -> (Float64(params[i]), i))
    return Float64[Float64(params[i]) for i in sorted_order], sorted_order
end

function _nearest_sorted_param_index(sorted_params::AbstractVector{<:Real}, sorted_order::AbstractVector{<:Integer}, target::Real)
    isempty(sorted_order) && return 0
    target_value = Float64(target)
    upper = searchsortedfirst(sorted_params, target_value)
    if upper <= 1
        return Int(sorted_order[1])
    elseif upper > length(sorted_order)
        return Int(sorted_order[end])
    end
    lower = upper - 1
    lower_dist = abs(Float64(sorted_params[lower]) - target_value)
    upper_dist = abs(Float64(sorted_params[upper]) - target_value)
    if lower_dist < upper_dist
        return Int(sorted_order[lower])
    elseif upper_dist < lower_dist
        return Int(sorted_order[upper])
    end
    return min(Int(sorted_order[lower]), Int(sorted_order[upper]))
end

function _snapshot_special_points_payload(session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    points = Dict{String, Any}[]
    for entry in snapshot.branches
        br = entry.branch
        bk = br.branch
        hasproperty(bk, :specialpoint) || continue
        specials = getproperty(bk, :specialpoint)
        (isnothing(specials) || isempty(specials)) && continue
        traces = _session_branch_phase_payloads_cached(session, entry)
        isempty(traces) && continue
        raw = traces[1]
        np = length(raw.params)
        np == 0 && continue
        sorted_params, sorted_order = _sorted_param_lookup(raw.params)
        for sp in specials
            hasproperty(sp, :param) && hasproperty(sp, :type) || continue
            sp_type = lowercase(String(getproperty(sp, :type)))
            # Skip non-bifurcation markers: continuation segment endpoints and
            # undetermined/none tags would clutter the plot without scientific
            # meaning. Genuine bifurcations (fold, hopf, bp, pd, ns, …) remain.
            sp_type in ("none", "nd", "endpoint") && continue
            sp_param = Float64(getproperty(sp, :param))
            best = _nearest_sorted_param_index(sorted_params, sorted_order, sp_param)
            item = Dict{String, Any}(
                "type" => sp_type,
                "param" => sp_param,
                "period" => br.period,
                "branchId" => entry.id,
                "pointIndex" => best,
            )
            for (label, values) in zip(raw.labels, raw.states)
                item[label] = Float64(values[best])
            end
            push!(points, item)
        end
    end
    return points
end

function _snapshot_payload(session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    state_labels = _state_axis_labels(session.system isa ContinuousODE ? state_dim(session.system) : session.system.dim)
    traces, trace_columns = _snapshot_trace_payload(session, snapshot)
    Dict(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => string(snapshot.created_at),
        "stateLabels" => state_labels,
        "availableProperties" => ["param", state_labels..., "period", "phase", "regime", "stabilityCode", "pointIndex"],
        "branches" => [_branch_summary(session, entry) for entry in snapshot.branches],
        "traces" => traces,
        "traceColumns" => trace_columns,
        "specialPoints" => _snapshot_special_points_payload(session, snapshot),
        "refinementSummary" => copy(snapshot.refinement_summary)
    )
end

function _plot_layout_payload(session::WorkbenchSession)
    analysis_type = session.analysis_type
    if analysis_type == "atlas"
        bf = session.data["brute_force"]
        return Dict(
            "xTitle" => String(bf.param_name),
            "yTitle" => "x (Poincaré section)",
            "title" => "$(session.system_label) — Automatic continuation atlas"
        )
    elseif analysis_type == "continuation"
        param_name = isempty(session.system.param_names) ? "param" : _as_string(get(session.run_config, "bifurcationParam", String(first(session.system.param_names))), String(first(session.system.param_names)))
        return Dict(
            "xTitle" => param_name,
            "yTitle" => "x (Poincaré section)",
            "title" => "$(session.system_label) — Continuation branches"
        )
    elseif analysis_type == "brute_force"
        bf = session.data["brute_force"]
        return Dict(
            "xTitle" => String(bf.param_name),
            "yTitle" => "x₁",
            "title" => "$(session.system_label) — Brute-force diagram"
        )
    elseif analysis_type == "lyapunov_diagram"
        result = session.data["lyapunov_diagram"]
        return Dict(
            "xTitle" => String(result.param_name),
            "yTitle" => "Largest Lyapunov exponent",
            "title" => "$(session.system_label) — Lyapunov diagram"
        )
    elseif analysis_type == "lyapunov_field"
        result = session.data["lyapunov_field"]
        a_index = something(findfirst(==(result.param_names[1]), session.system.param_names), 1)
        b_index = something(findfirst(==(result.param_names[2]), session.system.param_names), min(length(session.system.param_names), 2))
        a_linked = _resolve_map_linked_param_indices(session.system, session.run_config, "mapALinkedParams", a_index, b_index)
        b_linked = _resolve_map_linked_param_indices(session.system, session.run_config, "mapBLinkedParams", b_index, a_index)
        return Dict(
            "xTitle" => _axis_sweep_label(session.system, a_index, a_linked),
            "yTitle" => _axis_sweep_label(session.system, b_index, b_linked),
            "title" => "$(session.system_label) — Lyapunov field"
        )
    elseif analysis_type == "codim2_curves"
        result = session.data["bifurcation_map"]
        a_index = something(findfirst(==(result.param_names[1]), session.system.param_names), 1)
        b_index = something(findfirst(==(result.param_names[2]), session.system.param_names), min(length(session.system.param_names), 2))
        a_linked = _resolve_map_linked_param_indices(session.system, session.run_config, "mapALinkedParams", a_index, b_index)
        b_linked = _resolve_map_linked_param_indices(session.system, session.run_config, "mapBLinkedParams", b_index, a_index)
        return Dict(
            "xTitle" => _axis_sweep_label(session.system, a_index, a_linked),
            "yTitle" => _axis_sweep_label(session.system, b_index, b_linked),
            "title" => "$(session.system_label) — Codim-2 curves"
        )
    elseif analysis_type == "phase_portrait"
        labels = session.system isa ContinuousODE ? _phase_state_labels(session.system) : _state_axis_labels(state_dim(session.system))
        return Dict(
            "xTitle" => get(labels, 1, "x1"),
            "yTitle" => get(labels, 2, "x2"),
            "title" => "$(session.system_label) — Phase portrait"
        )
    elseif analysis_type == "power_spectrum"
        spectra = get(session.data, "power_spectrum", PowerSpectrumResult[])
        state_label = isempty(spectra) ? "Observed state" : "x_$(first(spectra).state_index)"
        return Dict(
            "xTitle" => "Time",
            "yTitle" => state_label,
            "title" => "$(session.system_label) — Power spectrum"
        )
    elseif analysis_type == "skeleton"
        return Dict(
            "xTitle" => "Period",
            "yTitle" => "Representative x₁",
            "title" => "$(session.system_label) — Periodic skeleton"
        )
    elseif analysis_type == "basins"
        return Dict(
            "xTitle" => "x₁ initial condition",
            "yTitle" => "x₂ initial condition",
            "title" => "$(session.system_label) — Basins of attraction"
        )
    elseif analysis_type == "bifurcation_map"
        result = session.data["bifurcation_map"]
        a_index = something(findfirst(==(result.param_names[1]), session.system.param_names), 1)
        b_index = something(findfirst(==(result.param_names[2]), session.system.param_names), min(length(session.system.param_names), 2))
        a_linked = _resolve_map_linked_param_indices(session.system, session.run_config, "mapALinkedParams", a_index, b_index)
        b_linked = _resolve_map_linked_param_indices(session.system, session.run_config, "mapBLinkedParams", b_index, a_index)
        return Dict(
            "xTitle" => _axis_sweep_label(session.system, a_index, a_linked),
            "yTitle" => _axis_sweep_label(session.system, b_index, b_linked),
            "title" => "$(session.system_label) — 2D bifurcation map"
        )
    end

    return Dict(
        "xTitle" => "x",
        "yTitle" => "y",
        "title" => session.system_label
    )
end

function _codim2_curve_overlay_payload(curve::Codim2CurveResult, index::Int)
    palette = ["#111827", "#0f766e", "#ea580c", "#7c3aed"]
    dashes = ["solid", "dash", "dot", "dashdot"]
    valid = findall(curve.valid_mask)
    return Dict(
        "name" => "$(uppercase(String(curve.bifurcation_kind))) (period $(curve.period))",
        "x" => copy(curve.primary_values[valid]),
        "y" => copy(curve.secondary_values[valid]),
        "period" => curve.period,
        "bifurcationKind" => String(curve.bifurcation_kind),
        "engine" => String(curve.engine),
        "lineColor" => palette[mod1(index, length(palette))],
        "lineDash" => dashes[mod1(index, length(dashes))]
    )
end

function _atlas_window_payload(window::AtlasWindow)
    Dict(
        "id" => window.id,
        "period" => window.period,
        "paramMin" => window.param_min,
        "paramMax" => window.param_max,
        "confidence" => window.mean_confidence,
        "status" => String(window.status),
        "support" => window.support,
        "classification" => String(window.classification),
        "priorityScore" => window.priority_score,
        "diagnostics" => _plain(window.diagnostics)
    )
end

function _atlas_gap_payload(gap::AtlasGap)
    Dict(
        "id" => gap.id,
        "period" => gap.period,
        "paramMin" => gap.param_min,
        "paramMax" => gap.param_max,
        "confidence" => gap.confidence,
        "reason" => String(gap.reason),
        "retryable" => gap.retryable,
        "depth" => gap.depth,
        "diagnostics" => _plain(gap.diagnostics)
    )
end

function _atlas_seed_point_payload(result::AtlasResult)
    payload = Dict{String, Any}[]
    for record in result.branch_records
        points = _branch_points(record.branch)
        isempty(points) && continue
        first_point = first(points)
        push!(payload, Dict(
            "id" => record.id,
            "period" => record.branch.period,
            "x" => first_point.param,
            "y" => getproperty(first_point, :x1),
            "param" => record.seed_param,
            "source" => _as_string(get(record.diagnostics, "source", "atlas-initial"), "atlas-initial"),
            "confidence" => _as_float(get(record.diagnostics, "reconConfidence", record.coverage_score), record.coverage_score)
        ))
    end
    return payload
end

function _plot_payload(session::WorkbenchSession; omit_current_snapshot::Bool=false)
    current_payload = isnothing(session.current_snapshot) ? nothing :
        (omit_current_snapshot ? _omitted_snapshot_payload(session.current_snapshot)
                               : _snapshot_payload(session, session.current_snapshot))
    preview_payload = isnothing(session.preview_snapshot) ? nothing :
        _snapshot_payload(session, session.preview_snapshot)
    analysis_type = session.analysis_type
    if analysis_type == "atlas"
        bf = session.data["brute_force"]
        result = session.data["atlas_result"]
        brute_force_properties = ["param", _state_axis_labels(size(bf.points, 2))..., "pointIndex"]
        return Dict(
            "kind" => "overlay",
            "layout" => _plot_layout_payload(session),
            "bruteForce" => Dict(
                "x" => copy(bf.params),
                "y" => copy(bf.points[:, 1]),
                "pointData" => _point_data_payload(bf.params, bf.points),
                "availableProperties" => brute_force_properties,
                "stateLabels" => _state_axis_labels(size(bf.points, 2))
            ),
            "currentSnapshot" => current_payload,
            "previewSnapshot" => preview_payload,
            "atlas" => Dict(
                "windows" => [_atlas_window_payload(window) for window in result.windows],
                "gaps" => [_atlas_gap_payload(gap) for gap in result.gaps],
                "seedPoints" => _atlas_seed_point_payload(result),
                "coverageSummary" => _plain(result.coverage_summary)
                # `diagnostics` (per-window/per-gap debug info) is deliberately
                # omitted from the default API payload — it can run 100–500 kB
                # on large atlas sessions and the frontend never consumes it.
                # If a future client needs it, expose via a dedicated endpoint
                # rather than re-inflating every /api/runs/:id response.
            )
        )
    elseif analysis_type == "continuation"
        return Dict(
            "kind" => "overlay",
            "layout" => _plot_layout_payload(session),
            "bruteForce" => Dict("x" => Float64[], "y" => Float64[], "pointData" => Dict{String, Any}(), "availableProperties" => String[], "stateLabels" => String[]),
            "currentSnapshot" => current_payload,
            "previewSnapshot" => nothing
        )
    elseif analysis_type == "brute_force"
        bf = session.data["brute_force"]
        return Dict(
            "kind" => "scatter",
            "layout" => _plot_layout_payload(session),
            "series" => [Dict("name" => "Brute force", "x" => copy(bf.params), "y" => copy(bf.points[:, 1]), "mode" => "markers")],
            "pointData" => _point_data_payload(bf.params, bf.points),
            "availableProperties" => ["param", _state_axis_labels(size(bf.points, 2))..., "pointIndex"]
        )
    elseif analysis_type == "lyapunov_diagram"
        result = session.data["lyapunov_diagram"]
        stable_indices = findall(idx -> !(result.estimation_statuses[idx] == :ok && isfinite(result.exponents[idx]) && result.exponents[idx] > result.neutral_tolerance), eachindex(result.params))
        unstable_indices = findall(idx -> result.estimation_statuses[idx] == :ok && isfinite(result.exponents[idx]) && result.exponents[idx] > result.neutral_tolerance, eachindex(result.params))
        return Dict(
            "kind" => "scatter",
            "layout" => _plot_layout_payload(session),
            "series" => [
                Dict(
                    "name" => "Non-positive / neutral exponent",
                    "x" => result.params[stable_indices],
                    "y" => result.exponents[stable_indices],
                    "mode" => "markers",
                    "markerColor" => "#60a5fa"
                ),
                Dict(
                    "name" => "Positive exponent",
                    "x" => result.params[unstable_indices],
                    "y" => result.exponents[unstable_indices],
                    "mode" => "markers",
                    "markerColor" => "#f87171"
                )
            ],
            "pointData" => _lyapunov_point_data_payload(result),
            "availableProperties" => ["param", "exponent", "sampleCount", "classificationCode", "estimationStatusCode", "stabilityCode", "pointIndex"]
        )
    elseif analysis_type == "lyapunov_field"
        result = session.data["lyapunov_field"]
        layer = Dict(
            "z" => _matrix_row_payload(result.exponents'),
            "neutralTolerance" => result.neutral_tolerance,
            "colorbarTitle" => "Largest Lyapunov exponent",
            "zeroContourLabel" => "Zero exponent"
        )
        return Dict(
            "kind" => "heatmap",
            "layout" => _plot_layout_payload(session),
            "x" => copy(result.a_grid),
            "y" => copy(result.b_grid),
            "z" => _matrix_row_payload(result.exponents'),
            "colorbarTitle" => "Largest Lyapunov exponent",
            "maxPeriod" => 1,
            "zeroLabel" => "0",
            "lyapunovLayer" => layer
        )
    elseif analysis_type == "codim2_curves"
        result = session.data["bifurcation_map"]
        payload = Dict(
            "kind" => "heatmap",
            "layout" => _plot_layout_payload(session),
            "x" => copy(result.a_grid),
            "y" => copy(result.b_grid),
            "z" => _matrix_row_payload(result.periodicity'),
            "colorbarTitle" => "Period",
            "maxPeriod" => result.max_period,
            "zeroLabel" => "0 / chaotic",
            "curveOverlays" => [_codim2_curve_overlay_payload(curve, idx) for (idx, curve) in enumerate(get(session.data, "codim2_curves", Codim2CurveResult[]))]
        )
        if !isnothing(result.lyapunov)
            payload["lyapunovLayer"] = Dict(
                "z" => _matrix_row_payload(result.lyapunov.exponents'),
                "neutralTolerance" => result.lyapunov.neutral_tolerance,
                "colorbarTitle" => "Largest Lyapunov exponent",
                "zeroContourLabel" => "Zero exponent"
            )
        end
        return payload
    elseif analysis_type == "phase_portrait"
        result = session.data["phase_portrait"]
        traj_dim = size(result.trajectory, 2)
        labels = isempty(result.state_names) ? _state_axis_labels(traj_dim) : String.(result.state_names)
        isempty(labels) && traj_dim > 0 && (labels = _state_axis_labels(traj_dim))
        x_index = traj_dim >= 1 ? 1 : 0
        y_index = traj_dim >= 2 ? 2 : x_index
        z_index = traj_dim >= 3 ? 3 : 0
        available_properties = ["t", labels..., "pointIndex"]
        trajectory = Dict(
            "x" => _matrix_column_values(result.trajectory, x_index),
            "y" => _matrix_column_values(result.trajectory, y_index),
            "t" => copy(result.t)
        )
        poincare = Dict(
            "x" => _matrix_column_values(result.poincare_points, x_index),
            "y" => _matrix_column_values(result.poincare_points, y_index)
        )
        # Third state coordinate enables the frontend's 3D scene for >=3-state
        # systems (Rössler, Colpitts, MDB). pointData already carries every
        # state column; these mirror it on the trajectory/poincare blocks.
        if z_index > 0
            trajectory["z"] = _matrix_column_values(result.trajectory, z_index)
            poincare["z"] = _matrix_column_values(result.poincare_points, z_index)
        end
        return Dict(
            "kind" => "phase_portrait",
            "layout" => _plot_layout_payload(session),
            "trajectory" => trajectory,
            "poincare" => poincare,
            "stateLabels" => labels,
            "pointData" => _phase_point_data_payload(result),
            "availableProperties" => available_properties
        )
    elseif analysis_type == "power_spectrum"
        spectra = get(session.data, "power_spectrum", PowerSpectrumResult[])
        param_name = String(get(session.data, "spectrum_param_name", Symbol("p")))
        param_values = get(session.data, "spectrum_param_values", Float64[])
        return Dict(
            "kind" => "spectrum",
            "layout" => _plot_layout_payload(session),
            "timeTitle" => "Time",
            "signalTitle" => isempty(spectra) ? "Observed state" : "x_$(first(spectra).state_index)",
            "spectrumTitle" => "Frequency",
            "powerTitle" => "Power",
            "runs" => [
                Dict(
                    "name" => length(param_values) > idx ? "$(param_name) = $(round(param_values[idx], sigdigits=6))" : "Spectrum $(idx)",
                    "paramName" => param_name,
                    "paramValue" => length(param_values) > idx ? param_values[idx] : nothing,
                    "stateIndex" => result.state_index,
                    "t" => copy(result.t),
                    "signal" => copy(result.signal),
                    "frequency" => copy(result.frequency),
                    "power" => copy(result.power)
                )
                for (idx, result) in enumerate(spectra)
            ]
        )
    elseif analysis_type == "skeleton"
        skeleton = session.data["skeleton"]
        stable_points = [item for item in skeleton if item["stable"]]
        unstable_points = [item for item in skeleton if !item["stable"]]
        return Dict(
            "kind" => "scatter",
            "layout" => _plot_layout_payload(session),
            "series" => [
                Dict(
                    "name" => "Stable periodic orbits",
                    "x" => [item["period"] for item in stable_points],
                    "y" => [item["point"][1] for item in stable_points],
                    "mode" => "markers",
                    "markerColor" => "#60a5fa"
                ),
                Dict(
                    "name" => "Unstable periodic orbits",
                    "x" => [item["period"] for item in unstable_points],
                    "y" => [item["point"][1] for item in unstable_points],
                    "mode" => "markers",
                    "markerColor" => "#f87171"
                )
            ],
            "pointData" => _skeleton_point_data_payload(skeleton),
            "availableProperties" => ["period", _state_axis_labels(isempty(skeleton) ? 1 : maximum(length(item["point"]) for item in skeleton))..., "stabilityCode", "pointIndex"]
        )
    elseif analysis_type == "basins"
        result = session.data["basins"]
        return Dict(
            "kind" => "heatmap",
            "layout" => _plot_layout_payload(session),
            "x" => copy(result.x_grid),
            "y" => copy(result.y_grid),
            "z" => _matrix_row_payload(result.periodicity'),
            "colorbarTitle" => "Period",
            "maxPeriod" => result.max_period,
            "zeroLabel" => "0 / chaotic"
        )
    elseif analysis_type == "bifurcation_map"
        result = session.data["bifurcation_map"]
        payload = Dict(
            "kind" => "heatmap",
            "layout" => _plot_layout_payload(session),
            "x" => copy(result.a_grid),
            "y" => copy(result.b_grid),
            "z" => _matrix_row_payload(result.periodicity'),
            "colorbarTitle" => "Period",
            "maxPeriod" => result.max_period,
            "zeroLabel" => "0 / chaotic"
        )
        if !isnothing(result.lyapunov)
            payload["lyapunovLayer"] = Dict(
                "z" => _matrix_row_payload(result.lyapunov.exponents'),
                "neutralTolerance" => result.lyapunov.neutral_tolerance,
                "colorbarTitle" => "Largest Lyapunov exponent",
                "zeroContourLabel" => "Zero exponent"
            )
        end
        diagnostics = get(session.data, "diagnostics", Dict{String, Any}())
        grid_cache_diag = diagnostics isa AbstractDict ? get(diagnostics, "gridCache", Dict{String, Any}()) : Dict{String, Any}()
        status_summary = _map_status_plot_summary(grid_cache_diag isa AbstractDict ? get(grid_cache_diag, "status", nothing) : nothing)
        isnothing(status_summary) || (payload["classificationStatus"] = status_summary)
        lyapunov_summary = _map_lyapunov_plot_summary(grid_cache_diag isa AbstractDict ? get(grid_cache_diag, "lyapunov", nothing) : nothing)
        isnothing(lyapunov_summary) || (payload["lyapunovDiagnostics"] = lyapunov_summary)
        adaptive_summary = _map_adaptive_plot_summary(grid_cache_diag isa AbstractDict ? get(grid_cache_diag, "adaptiveRefinement", nothing) : nothing)
        isnothing(adaptive_summary) || (payload["adaptiveRefinement"] = adaptive_summary)
        return payload
    end

    return Dict("kind" => "empty", "layout" => _plot_layout_payload(session))
end

const _EXPORT_PAPER_FILLED_PERIOD_COLORS = [
    "#ffffff",
    "#fff3b0", "#b7e4c7", "#9ad1d4", "#a9def9", "#d0bdf4", "#f7b267",
    "#f79d84", "#f4845f", "#f25c54", "#84a59d", "#90be6d", "#6d597a",
]
const _EXPORT_PAPER_GRAYSCALE_COLORS = ["#111827", "#374151", "#6b7280", "#9ca3af", "#d1d5db"]
const _EXPORT_PAPER_COLOR_COLORS = ["#00224e", "#274c77", "#4f772d", "#90a955", "#dda15e", "#bc6c25"]
const _EXPORT_PAPER_FILLED_LYAPUNOV_STOPS = [0.0, 0.16, 0.32, 0.48, 0.5, 0.52, 0.68, 0.84, 1.0]
const _EXPORT_PAPER_FILLED_LYAPUNOV_COLORS = ["#12355b", "#2f6690", "#6fa3c8", "#d9e7f5", "#ffffff", "#fff3e6", "#f7b267", "#f4845f", "#d1495b"]
const _EXPORT_PAPER_FILLED_OVERFLOW = "#6b7280"
const _WORKBENCH_BACKEND_EXPORT_MAX_WIDTH = 8000
const _WORKBENCH_BACKEND_EXPORT_MAX_HEIGHT = 8000
const _WORKBENCH_BACKEND_EXPORT_MAX_SCALE = 6.0

function _optional_float(value)
    isnothing(value) && return nothing
    value isa AbstractString && isempty(strip(String(value))) && return nothing
    return try
        _as_float(value)
    catch
        nothing
    end
end

function _export_requested_label(raw_labels, key::AbstractString, fallback::AbstractString="")
    raw_labels isa AbstractDict || return fallback
    value = get(raw_labels, key, fallback)
    return _as_string(value, fallback)
end

function _workbench_export_controls(payload::AbstractDict{<:AbstractString, <:Any}, session::WorkbenchSession)
    raw_labels = get(payload, "labels", Dict{String, Any}())
    layout = _plot_layout_payload(session)
    width = clamp(_as_int(get(payload, "width", 1800), 1800), 400, _WORKBENCH_BACKEND_EXPORT_MAX_WIDTH)
    height = clamp(_as_int(get(payload, "height", 1000), 1000), 300, _WORKBENCH_BACKEND_EXPORT_MAX_HEIGHT)
    scale = clamp(_as_float(get(payload, "scale", 2.0), 2.0), 1.0, _WORKBENCH_BACKEND_EXPORT_MAX_SCALE)
    return Dict{String, Any}(
        "format" => lowercase(_as_string(get(payload, "format", "png"), "png")),
        "theme" => lowercase(_as_string(get(payload, "theme", "light"), "light")),
        "stylePreset" => lowercase(_as_string(get(payload, "stylePreset", "screen"), "screen")),
        "heatmapView" => lowercase(_as_string(get(payload, "heatmapView", "period"), "period")),
        "width" => width,
        "height" => height,
        "scale" => scale,
        "pixelWidth" => round(Int, width * scale),
        "pixelHeight" => round(Int, height * scale),
        "title" => _export_requested_label(raw_labels, "title", _as_string(get(layout, "title", session.system_label), session.system_label)),
        "xlabel" => _export_requested_label(raw_labels, "x", _as_string(get(layout, "xTitle", "x"), "x")),
        "ylabel" => _export_requested_label(raw_labels, "y", _as_string(get(layout, "yTitle", "y"), "y")),
        "colorbarLabel" => _export_requested_label(raw_labels, "colorbar", ""),
        "fontFamily" => _as_string(get(payload, "fontFamily", "Inter, sans-serif"), "Inter, sans-serif"),
        "titleFontSize" => _as_int(get(payload, "titleFontSize", 18), 18),
        "axisTitleFontSize" => _as_int(get(payload, "axisTitleFontSize", 16), 16),
        "tickFontSize" => _as_int(get(payload, "tickFontSize", 12), 12),
        "colorbarFontSize" => _as_int(get(payload, "colorbarFontSize", 12), 12),
        "lineWidth" => _as_float(get(payload, "lineWidth", 2.1), 2.1),
        "showLegend" => _as_bool(get(payload, "showLegend", true), true),
        "logX" => _as_bool(get(payload, "logX", false), false),
        "logY" => _as_bool(get(payload, "logY", false), false),
        "lyapunovColorMin" => _optional_float(get(payload, "lyapunovColorMin", nothing)),
        "lyapunovColorMax" => _optional_float(get(payload, "lyapunovColorMax", nothing)),
        "lyapunovMaskXBelow" => _optional_float(get(payload, "lyapunovMaskXBelow", nothing)),
    )
end

function _backend_export_available(session::WorkbenchSession, controls::AbstractDict{<:AbstractString, <:Any})
    _plot_payload(session)["kind"] == "heatmap" || return false
    get(controls, "format", "png") == "png" || return false
    return session.analysis_type in ("basins", "bifurcation_map", "lyapunov_field", "codim2_curves")
end

function _export_period_color_vector(max_period::Int, style_preset::AbstractString)
    if style_preset == "paper_filled"
        return [
            period == 0 ? first(_EXPORT_PAPER_FILLED_PERIOD_COLORS) :
            (period < length(_EXPORT_PAPER_FILLED_PERIOD_COLORS) ? _EXPORT_PAPER_FILLED_PERIOD_COLORS[period + 1] : _EXPORT_PAPER_FILLED_OVERFLOW)
            for period in 0:max_period
        ]
    elseif style_preset == "paper_grayscale"
        return [_EXPORT_PAPER_GRAYSCALE_COLORS[mod1(period + 1, length(_EXPORT_PAPER_GRAYSCALE_COLORS))] for period in 0:max_period]
    elseif style_preset == "paper_color"
        return [_EXPORT_PAPER_COLOR_COLORS[mod1(period + 1, length(_EXPORT_PAPER_COLOR_COLORS))] for period in 0:max_period]
    end
    return cgrad(:tab10, max(max_period + 1, 2), categorical=true)
end

function _export_period_ticks(max_period::Int; zero_label::AbstractString="0 / chaotic", paper_filled::Bool=false)
    periods = collect(0:max_period)
    labels = [period == 0 ? String(zero_label) : paper_filled ? "P$(period)" : string(period) for period in periods]
    return (periods, labels)
end

function _mask_lyapunov_columns(exponents::AbstractMatrix{<:Real},
                                x_values::AbstractVector{<:Real},
                                threshold::Union{Nothing, Float64})
    isnothing(threshold) && return Matrix{Float64}(exponents)
    masked = Matrix{Float64}(exponents)
    for (idx, x) in enumerate(x_values)
        x < threshold || continue
        masked[:, idx] .= NaN
    end
    return masked
end

function _finite_matrix_absmax(matrix::AbstractMatrix{<:Real}, floor::Float64=1e-6)
    result = floor
    for value in matrix
        value_f = Float64(value)
        isfinite(value_f) || continue
        result = max(result, abs(value_f))
    end
    return result
end

function _export_theme_colors(style_preset::AbstractString, theme::AbstractString)
    if style_preset in ("paper_color", "paper_grayscale", "paper_filled")
        return (paper="#ffffff", plot="#ffffff", foreground="#111827")
    elseif theme == "dark"
        return (paper="#020617", plot="#020617", foreground="#e2e8f0")
    end
    return (paper="#ffffff", plot="#ffffff", foreground="#0f172a")
end

function _base_export_plot_kwargs(controls::AbstractDict{<:AbstractString, <:Any}; show_legend::Bool=false)
    theme = _export_theme_colors(_as_string(get(controls, "stylePreset", "screen"), "screen"), _as_string(get(controls, "theme", "light"), "light"))
    return (
        size=(Int(get(controls, "pixelWidth", 1800)), Int(get(controls, "pixelHeight", 1000))),
        dpi=100,
        xlabel=_as_string(get(controls, "xlabel", "x"), "x"),
        ylabel=_as_string(get(controls, "ylabel", "y"), "y"),
        title=_as_string(get(controls, "title", ""), ""),
        legend=show_legend ? :topright : false,
        framestyle=:box,
        grid=false,
        background_color=theme.paper,
        background_color_inside=theme.plot,
        foreground_color_subplot=theme.foreground,
        foreground_color_text=theme.foreground,
        fontfamily=_as_string(get(controls, "fontFamily", "Inter, sans-serif"), "Inter, sans-serif"),
        titlefontsize=_as_int(get(controls, "titleFontSize", 18), 18),
        guidefontsize=_as_int(get(controls, "axisTitleFontSize", 16), 16),
        tickfontsize=_as_int(get(controls, "tickFontSize", 12), 12),
        xscale=_as_bool(get(controls, "logX", false), false) ? :log10 : :identity,
        yscale=_as_bool(get(controls, "logY", false), false) ? :log10 : :identity,
    )
end

function _backend_heatmap_period_plot(result::Union{BifurcationMapResult, BasinsResult},
                                      controls::AbstractDict{<:AbstractString, <:Any})
    x_values = result isa BifurcationMapResult ? result.a_grid : result.x_grid
    y_values = result isa BifurcationMapResult ? result.b_grid : result.y_grid
    max_period = result.max_period
    style_preset = _as_string(get(controls, "stylePreset", "screen"), "screen")
    period_grid = result.periodicity'
    period_colors = _export_period_color_vector(max_period, style_preset)
    color = period_colors isa AbstractVector ? cgrad(period_colors, categorical=true) : period_colors
    ticks = _export_period_ticks(max_period; paper_filled=style_preset == "paper_filled")
    plot_kwargs = _base_export_plot_kwargs(controls)
    p = heatmap(x_values, y_values, period_grid;
        color=color,
        colorbar=true,
        clims=(-0.5, max_period + 0.5),
        colorbar_ticks=ticks,
        colorbar_title=_as_string(get(controls, "colorbarLabel", "Period"), "Period"),
        plot_kwargs...)
    if style_preset == "paper_filled" && max_period >= 1
        contour!(p, x_values, y_values, period_grid;
            levels=collect(0.5:1.0:max(0.5, max_period - 0.5)),
            linewidth=1.15,
            color=:black,
            label="")
    end
    return p
end

function _backend_heatmap_lyapunov_plot(result::BifurcationMapResult,
                                        controls::AbstractDict{<:AbstractString, <:Any})
    isnothing(result.lyapunov) && error("This heatmap does not have a co-computed Lyapunov field to export.")
    return _backend_heatmap_lyapunov_plot(result.lyapunov, controls; x_values=result.a_grid, y_values=result.b_grid)
end

function _backend_heatmap_lyapunov_plot(field::LyapunovFieldResult,
                                        controls::AbstractDict{<:AbstractString, <:Any};
                                        x_values::AbstractVector=field.a_grid,
                                        y_values::AbstractVector=field.b_grid)
    style_preset = _as_string(get(controls, "stylePreset", "screen"), "screen")
    requested_view = _as_string(get(controls, "heatmapView", "lyapunov"), "lyapunov")
    heatmap_view = requested_view == "lyapunov_zero_contour" ? "lyapunov_zero_contour" : "lyapunov"
    exponents = _mask_lyapunov_columns(field.exponents', x_values, get(controls, "lyapunovMaskXBelow", nothing))
    max_abs = max(_finite_matrix_absmax(exponents, 1e-6), field.neutral_tolerance)
    min_clamp = get(controls, "lyapunovColorMin", nothing)
    max_clamp = get(controls, "lyapunovColorMax", nothing)
    color_min = isnothing(min_clamp) ? -max_abs : Float64(min_clamp)
    color_max = isnothing(max_clamp) ? max_abs : Float64(max_clamp)
    color_min < color_max || ((color_min, color_max) = (-max_abs, max_abs))
    color = if style_preset == "paper_filled"
        cgrad(_EXPORT_PAPER_FILLED_LYAPUNOV_COLORS, _EXPORT_PAPER_FILLED_LYAPUNOV_STOPS)
    elseif style_preset == "paper_grayscale"
        cgrad(_EXPORT_PAPER_GRAYSCALE_COLORS)
    elseif style_preset == "paper_color"
        cgrad(:cividis)
    else
        cgrad(:balance)
    end
    plot_kwargs = _base_export_plot_kwargs(controls)
    p = heatmap(x_values, y_values, exponents;
        color=color,
        colorbar=true,
        clims=(color_min, color_max),
        colorbar_title=_as_string(get(controls, "colorbarLabel", "Largest Lyapunov exponent"), "Largest Lyapunov exponent"),
        plot_kwargs...)
    if heatmap_view == "lyapunov_zero_contour" || style_preset == "paper_filled"
        contour!(p, x_values, y_values, exponents;
            levels=[0.0],
            linewidth=max(2.0, _as_float(get(controls, "lineWidth", 2.1), 2.1)),
            color=:black,
            label="")
    end
    return p
end

function _backend_codim2_overlay!(p, curves::AbstractVector{Codim2CurveResult}, line_width::Float64)
    palette = [:black, :darkcyan, :darkorange3, :purple4]
    dashes = [:solid, :dash, :dot, :dashdot]
    for (idx, curve) in enumerate(curves)
        label = _codim2_curve_label(curve)
        for run in _codim2_valid_runs(curve)
            plot!(p,
                curve.primary_values[run],
                curve.secondary_values[run];
                color=palette[mod1(idx, length(palette))],
                linestyle=dashes[mod1(idx, length(dashes))],
                linewidth=max(1.5, line_width + 0.4),
                label=label)
            label = ""
        end
    end
    return p
end

function _build_backend_heatmap_export_plot(session::WorkbenchSession,
                                            controls::AbstractDict{<:AbstractString, <:Any};
                                            log::Union{Nothing, Function}=nothing)
    log = isnothing(log) ? (_ -> nothing) : log
    style_preset = _as_string(get(controls, "stylePreset", "screen"), "screen")
    if session.analysis_type == "basins"
        log("[PHASE] Building basins heatmap")
        return _backend_heatmap_period_plot(session.data["basins"], controls)
    elseif session.analysis_type == "lyapunov_field"
        log("[PHASE] Building Lyapunov-field heatmap")
        return _backend_heatmap_lyapunov_plot(session.data["lyapunov_field"], controls)
    elseif session.analysis_type == "bifurcation_map"
        result = session.data["bifurcation_map"]
        if get(controls, "heatmapView", "period") != "period" && !isnothing(result.lyapunov)
            log("[PHASE] Building Lyapunov heatmap")
            return _backend_heatmap_lyapunov_plot(result, controls)
        end
        log("[PHASE] Building periodicity heatmap")
        return _backend_heatmap_period_plot(result, controls)
    elseif session.analysis_type == "codim2_curves"
        result = session.data["bifurcation_map"]
        if get(controls, "heatmapView", "period") != "period" && !isnothing(result.lyapunov)
            log("[PHASE] Building Lyapunov heatmap with codim-2 overlays")
            p = _backend_heatmap_lyapunov_plot(result, controls)
        else
            log("[PHASE] Building periodicity heatmap with codim-2 overlays")
            p = _backend_heatmap_period_plot(result, controls)
        end
        plot!(p; legend=get(controls, "showLegend", true) ? :topright : false)
        _backend_codim2_overlay!(p, get(session.data, "codim2_curves", Codim2CurveResult[]), _as_float(get(controls, "lineWidth", 2.1), 2.1))
        return p
    end
    error("Backend PNG export is currently available only for heatmap analyses.")
end

function _backend_export_file_stem(session::WorkbenchSession, controls::AbstractDict{<:AbstractString, <:Any})
    normalized_label = Unicode.normalize(session.system_label; stripmark=true)
    safe_label = lowercase(normalized_label)
    safe_label = replace(safe_label, r"[^a-z0-9]+" => "_")
    safe_label = strip(safe_label, '_')
    isempty(safe_label) && (safe_label = "workbench")
    suffix = get(controls, "heatmapView", "period") == "period" ? "period" : String(get(controls, "heatmapView", "period"))
    return "$(safe_label)_$(session.analysis_type)_$(suffix)"
end

function _backend_export_png_bytes(p)
    io = IOBuffer()
    try
        png(p, io)
        return take!(io)
    catch err
        if err isa MethodError
            return mktempdir() do temp_dir
                file_path = joinpath(temp_dir, "export.png")
                savefig(p, file_path)
                read(file_path)
            end
        end
        rethrow()
    end
end

function _run_backend_heatmap_export(session::WorkbenchSession,
                                     payload::AbstractDict{<:AbstractString, <:Any};
                                     on_active::Union{Nothing, Function}=nothing)
    controls = _workbench_export_controls(payload, session)
    _backend_export_available(session, controls) || error("Backend PNG export is currently available only for heatmap-style basins, 2D maps, and codim-2 map overlays.")
    get(controls, "format", "png") == "png" || error("Backend export currently supports PNG only.")

    log_file = isnothing(session.log_file) || isempty(session.log_file) ? _workbench_log_path(session.id, "export", session.system_key) : session.log_file
    log = _workbench_logger(log_file)
    _begin_workbench_active_log(log_file) || throw(WorkbenchBusyError("Another workbench task is already running. Wait for it to finish before starting a backend export."))
    started_ns = time_ns()
    try
        !isnothing(on_active) && on_active()
        log("[PHASE] Starting backend export")
        log("Starting backend PNG export for session='$(session.id)' analysis='$(session.analysis_type)' style='$(get(controls, "stylePreset", "screen"))'.")
        log("Using stored workbench session data; no analysis is rerun.")
        _check_workbench_abort()
        p = _build_backend_heatmap_export_plot(session, controls; log=log)
        _check_workbench_abort()
        log("[PHASE] Writing PNG")
        bytes = _backend_export_png_bytes(p)
        _check_workbench_abort()
        runtime_ms = round((time_ns() - started_ns) / 1.0e6, digits=2)
        log("[PHASE] Finalising")
        log("Backend export complete in $(runtime_ms) ms")
        filename = _backend_export_file_stem(session, controls) * ".png"
        return HTTP.Response(200, [
            "Content-Type" => "image/png",
            "Content-Disposition" => "attachment; filename=\"$(filename)\"",
        ], bytes)
    catch err
        if err isa WorkbenchAbortedError
            log("[PHASE] Aborted")
            log("Backend export aborted by user after $(round((time_ns() - started_ns) / 1.0e6, digits=2)) ms")
            return _api_response(Dict("aborted" => true))
        end
        bt = catch_backtrace()
        log("ERROR: $(sprint(io -> showerror(io, err, bt)))")
        throw(ErrorException("$(sprint(showerror, err)) See log: $(log_file)"))
    finally
        _clear_workbench_active_log(log_file)
        _reset_workbench_abort()
    end
end

function _session_payload(session::WorkbenchSession; omit_current_snapshot::Bool=false)
    periods = _as_int_vector(get(session.run_config, "periods", Int[]), Int[])
    skeleton_params = _as_float_vector(get(session.run_config, "skeletonParams", Float64[]), Float64[])
    atlas_summary = session.analysis_type == "atlas" ? _plain(get(session.data, "coverage_summary", Dict{String, Any}())) : nothing
    diagnostics = _plain(get(session.data, "diagnostics", Dict{String, Any}()))
    Dict(
        "id" => session.id,
        "analysisType" => session.analysis_type,
        "systemKey" => session.system_key,
        "systemLabel" => session.system_label,
        "paramNames" => [String(name) for name in session.system.param_names],
        "parameterDocs" => get(_workbench_system_spec(session.system_key), "parameterDocs", Dict{String, Any}()),
        "plot" => _plot_payload(session; omit_current_snapshot=omit_current_snapshot),
        "currentSnapshot" => isnothing(session.current_snapshot) ? nothing : _snapshot_metadata_payload(session, session.current_snapshot),
        "previewSnapshot" => isnothing(session.preview_snapshot) ? nothing : _snapshot_metadata_payload(session, session.preview_snapshot),
        "historyLength" => length(session.history),
        "history" => [_snapshot_summary(snapshot) for snapshot in session.history],
        "periods" => periods,
        "skeletonParams" => skeleton_params,
        "supportsRefinement" => session.analysis_type == "atlas",
        "hasPriorDiscovery" => _session_has_prior_discovery(session),
        "savedFile" => session.saved_file,
        "analysisRuntimeMs" => _session_total_runtime_ms(session),
        "logFile" => session.log_file,
        "resultFile" => session.result_file,
        "cacheKey" => session.cache_key,
        "cacheHit" => session.cache_hit,
        "runConfig" => copy(session.run_config),
        "diagnostics" => diagnostics,
        "uiState" => _plain(session.ui_state),
        "atlasCoverageSummary" => atlas_summary,
        "atlasGapCount" => session.analysis_type == "atlas" ? length(session.data["atlas_result"].gaps) : nothing,
        "atlasWindowCount" => session.analysis_type == "atlas" ? length(session.data["atlas_result"].windows) : nothing
    )
end

_session_total_runtime_ms(session::WorkbenchSession) = session.analysis_runtime_ms + session.preview_runtime_ms

function _record_preview_runtime!(session::WorkbenchSession, runtime_ms::Real)
    session.preview_runtime_ms += max(0.0, Float64(runtime_ms))
    return session
end

function _apply_preview_snapshot!(session::WorkbenchSession)
    isnothing(session.preview_snapshot) && error("No preview is available to apply.")
    !isnothing(session.current_snapshot) && push!(session.history, session.current_snapshot)
    session.current_snapshot = session.preview_snapshot
    session.preview_snapshot = nothing
    _prune_session_trace_cache!(session)
    session.analysis_runtime_ms += session.preview_runtime_ms
    session.preview_runtime_ms = 0.0
    return session
end

function _applied_workbench_result_path(session::WorkbenchSession)
    isnothing(session.result_file) && return nothing
    base, _ = splitext(session.result_file)
    suffix = ".refined.$(session.id)"
    refined_base = endswith(base, suffix) ? base : "$(base)$(suffix)"
    return "$(refined_base).jld2"
end

"""
    _persist_applied_preview_result!(session; log=nothing)

Persist an applied preview to a derived JLD2 result artifact and update
`session.result_file` to that artifact. The mutation and write are protected by
the workbench lock so route handlers and tests can call this helper directly.
"""
function _persist_applied_preview_result!(session::WorkbenchSession; log::Union{Nothing, Function}=nothing)
    lock(_WORKBENCH_LOCK) do
        target = _applied_workbench_result_path(session)
        if isnothing(target)
            !isnothing(log) && log("Preview snapshot applied; no result artifact was updated because this session has no resultFile.")
            return nothing
        end
        session.result_file = target
        session.cache_hit = false
        _write_workbench_result(session, target)
        !isnothing(log) && log("Preview snapshot applied and persisted to '$(target)'.")
        return target
    end
end

function _discard_preview_snapshot!(session::WorkbenchSession)
    session.preview_snapshot = nothing
    session.preview_runtime_ms = 0.0
    _prune_session_trace_cache!(session)
    return session
end

function _session_has_prior_discovery(session::WorkbenchSession)
    isnothing(session.current_snapshot) && return false
    return any(entry -> _as_bool(get(entry.metadata, "discovery", false), false),
               session.current_snapshot.branches)
end

function _normalize_selection(raw_selection::AbstractDict{<:AbstractString, <:Any})
    x1 = _as_float(get(raw_selection, "xMin", nothing), NaN)
    x2 = _as_float(get(raw_selection, "xMax", nothing), NaN)
    y1 = _as_float(get(raw_selection, "yMin", nothing), -Inf)
    y2 = _as_float(get(raw_selection, "yMax", nothing), Inf)
    (isfinite(x1) && isfinite(x2)) || error("Select a non-empty interval on the plot before requesting refinement.")
    xmin = min(x1, x2)
    xmax = max(x1, x2)
    ymax = max(y1, y2)
    ymin = min(y1, y2)
    xmax > xmin || error("The selected parameter interval must have positive width.")
    return (xMin=xmin, xMax=xmax, yMin=ymin, yMax=ymax)
end

function _entry_intersects_selection(session::WorkbenchSession, entry::WorkbenchBranchEntry, selection)
    traces = _session_branch_traces(session, entry.branch)
    for trace in traces, i in eachindex(trace.params)
        x = trace.params[i]
        y = trace.values[i]
        if isfinite(y) && selection.xMin <= x <= selection.xMax && selection.yMin <= y <= selection.yMax
            return true
        end
    end
    return false
end

function _branch_param_bounds(branch::BranchResult)
    points = _branch_points(branch)
    isempty(points) && return nothing
    params = Float64[pt.param for pt in points if isfinite(pt.param)]
    isempty(params) && return nothing
    return (minimum(params), maximum(params))
end

function _branch_extension_intervals(branch::BranchResult, selection; param_tol::Float64=1e-10)
    bounds = _branch_param_bounds(branch)
    isnothing(bounds) && return [(selection.xMin, selection.xMax)]

    lo, hi = bounds
    intervals = Tuple{Float64, Float64}[]
    if selection.xMin < lo - param_tol
        left_hi = min(selection.xMax, lo)
        left_hi - selection.xMin > param_tol && push!(intervals, (selection.xMin, left_hi))
    end
    if selection.xMax > hi + param_tol
        right_lo = max(selection.xMin, hi)
        selection.xMax - right_lo > param_tol && push!(intervals, (right_lo, selection.xMax))
    end
    return intervals
end

function _branch_refinement_intervals(branch::BranchResult, selection; param_tol::Float64=1e-10)
    bounds = _branch_param_bounds(branch)
    isnothing(bounds) && return [(selection.xMin, selection.xMax)]

    lo, hi = bounds
    intervals = Tuple{Float64, Float64}[]

    overlap_lo = max(selection.xMin, lo)
    overlap_hi = min(selection.xMax, hi)
    if overlap_hi - overlap_lo > param_tol
        push!(intervals, (overlap_lo, overlap_hi))
    end

    append!(intervals, _branch_extension_intervals(branch, selection; param_tol=param_tol))
    return intervals
end

function _suggest_refine_factor(branch::BranchResult, selection, base_config::ContinuationConfig)
    points = _branch_points(branch)
    local_pars = sort(Float64[pt.param for pt in points if selection.xMin <= pt.param <= selection.xMax])
    local_gaps = length(local_pars) >= 2 ? diff(local_pars) : Float64[]
    max_gap = isempty(local_gaps) ? abs(selection.xMax - selection.xMin) : maximum(local_gaps)
    base_ds = max(abs(base_config.ds), sqrt(eps(Float64)))
    factor = ceil(max(4.0, max_gap / base_ds))
    return clamp(Float64(factor), 2.0, 12.0)
end

function _manual_refinement_config(base_config::ContinuationConfig, selection;
                                   factor::Float64,
                                   newton_tol::Union{Nothing, Float64}=nothing,
                                   newton_max_iter::Union{Nothing, Int}=nothing)
    ds = abs(base_config.ds) / factor
    RefinementConfig(
        from_param=selection.xMin,
        to_param=selection.xMax,
        ds=ds,
        dsmax=max(ds, base_config.dsmax / factor),
        dsmin=min(base_config.dsmin, abs(base_config.ds) / factor^3),
        max_steps=max(base_config.max_steps, ceil(Int, base_config.max_steps * factor)),
        newton_tol=isnothing(newton_tol) ? base_config.newton_tol : newton_tol,
        newton_max_iter=isnothing(newton_max_iter) ? max(base_config.newton_max_iter, 30) : newton_max_iter,
        detect_bifurcation=base_config.detect_bifurcation,
        a=base_config.a,
        detect_fold=base_config.detect_fold,
        save_sol_every_step=base_config.save_sol_every_step,
        ode_jacobian_method=base_config.ode_jacobian_method
    )
end

function _selection_seed_points(session::WorkbenchSession, selection; max_points::Int=24)
    haskey(session.data, "brute_force") || return Vector{Vector{Float64}}()
    bf = session.data["brute_force"]
    indices = Int[]
    for idx in eachindex(bf.params)
        param = bf.params[idx]
        x1 = bf.points[idx, 1]
        selection.xMin <= param <= selection.xMax || continue
        isfinite(x1) || continue
        isfinite(selection.yMin) && x1 < selection.yMin && continue
        isfinite(selection.yMax) && x1 > selection.yMax && continue
        push!(indices, idx)
    end
    isempty(indices) && return Vector{Vector{Float64}}()

    keep = if length(indices) <= max_points
        indices
    else
        unique(round.(Int, range(first(indices), last(indices), length=max_points)))
    end

    return [vec(copy(bf.points[idx, :])) for idx in keep if idx in indices]
end

function _selection_search_bounds(search_min::AbstractVector,
                                  search_max::AbstractVector,
                                  selection,
                                  seed_points::Vector{Vector{Float64}};
                                  padding_fraction::Float64=0.15)
    lo = collect(Float64, search_min)
    hi = collect(Float64, search_max)

    if !isempty(seed_points)
        geometry = _orbit_geometry_summary(seed_points)
        if !isempty(geometry.center)
            common_dims = min(length(lo), length(geometry.center))
            if common_dims > 0
                pad = max.(geometry.span[1:common_dims] .* padding_fraction, fill(1e-2, common_dims))
                lo[1:common_dims] = max.(lo[1:common_dims], geometry.minima[1:common_dims] .- pad)
                hi[1:common_dims] = min.(hi[1:common_dims], geometry.maxima[1:common_dims] .+ pad)
            end
        end
    end

    if !isempty(lo) && isfinite(selection.yMin) && isfinite(selection.yMax)
        ypad = max((selection.yMax - selection.yMin) * padding_fraction, 1e-2)
        lo[1] = max(lo[1], selection.yMin - ypad)
        hi[1] = min(hi[1], selection.yMax + ypad)
    end

    return lo, hi
end

function _selection_skeleton_params(session::WorkbenchSession, selection, period::Int)
    params = Float64[]
    midpoint = (selection.xMin + selection.xMax) / 2
    configured = _as_float_vector(get(session.run_config, "skeletonParams", Float64[]), Float64[])
    append!(params, [value for value in configured if selection.xMin <= value <= selection.xMax])

    if session.analysis_type == "atlas" && haskey(session.data, "atlas_result")
        atlas_result = session.data["atlas_result"]
        for window in atlas_result.windows
            window.period == period || continue
            max(window.param_min, selection.xMin) <= min(window.param_max, selection.xMax) || continue
            push!(params, (window.param_min + window.param_max) / 2)
        end
        hidden_indices = _atlas_hidden_period_sample_indices(atlas_result.recon_samples, period)
        for idx in hidden_indices
            value = atlas_result.recon_samples[idx].param
            selection.xMin <= value <= selection.xMax && push!(params, value)
        end
    end

    push!(params, midpoint)
    sort!(unique!(params))
    return isempty(params) ? [midpoint] : params
end

function _selection_discovery_config(base_config::ContinuationConfig,
                                     selection;
                                     factor::Float64,
                                     newton_tol::Union{Nothing, Float64}=nothing,
                                     newton_max_iter::Union{Nothing, Int}=nothing)
    width = max(selection.xMax - selection.xMin, eps(Float64))
    ds = min(abs(base_config.ds) / max(factor, 1.0), width / 40)
    ds = max(ds, max(base_config.dsmin * 10, width / 200))
    return ContinuationConfig(
        p_min=selection.xMin,
        p_max=selection.xMax,
        ds=sign(base_config.ds) == 0 ? ds : sign(base_config.ds) * ds,
        dsmax=max(ds, min(abs(base_config.dsmax) / max(factor, 1.0), width / 4)),
        dsmin=min(base_config.dsmin, ds / max(factor^2, 1.0)),
        max_steps=max(base_config.max_steps, ceil(Int, base_config.max_steps * max(2.0, factor))),
        newton_tol=isnothing(newton_tol) ? base_config.newton_tol : newton_tol,
        newton_max_iter=isnothing(newton_max_iter) ? max(base_config.newton_max_iter, 30) : newton_max_iter,
        detect_bifurcation=base_config.detect_bifurcation,
        param_index=base_config.param_index,
        linked_param_indices=copy(base_config.linked_param_indices),
        a=base_config.a,
        detect_fold=base_config.detect_fold,
        save_sol_every_step=base_config.save_sol_every_step,
        ode_jacobian_method=base_config.ode_jacobian_method
    )
end

function _selection_discovery_candidate_set(session::WorkbenchSession,
                                            local_config::ContinuationConfig,
                                            period::Int,
                                            skeleton_param::Float64,
                                            local_search_min,
                                            local_search_max,
                                            seed_points::Vector{Vector{Float64}},
                                            n_initial::Int,
                                            tol::Float64,
                                            max_iter::Int,
                                            fd_step::Float64,
                                            solver;
                                            threaded_skeleton::Bool=false,
                                            threaded_branches::Bool=false)
    branch_errors = String[]
    branch_error_lock = ReentrantLock()
    # Isolate per-candidate continuation failures (e.g. a SingularException from a
    # degenerate Jacobian) so one bad discovery seed is recorded as an error
    # rather than escaping the threaded worker as a TaskFailedException and
    # aborting the entire refinement. The continuous path already funnels per-
    # branch failures through `on_error`; this guard also covers the discrete path
    # (which has no such callback) and any top-level throw from either.
    branches = try
        if session.system isa ContinuousODE
            _branches_for_skeleton_param(
                session.system,
                local_config,
                period,
                skeleton_param,
                session.base_params;
                search_min=local_search_min,
                search_max=local_search_max,
                n_initial=n_initial,
                extra_seed_points=seed_points,
                tol=tol,
                max_iter=max_iter,
                fd_step=fd_step,
                solver=solver,
                reltol=_session_reltol(session),
                abstol=_session_abstol(session),
                min_crossing_time=_as_float(get(session.run_config, "minCrossingTime", 1e-6), 1e-6),
                threaded_skeleton=threaded_skeleton,
                threaded_branches=threaded_branches,
                on_error=message -> lock(branch_error_lock) do
                    push!(branch_errors, String(message))
                end
            )
        else
            _discrete_candidate_branches(
                session.system,
                local_config,
                period,
                skeleton_param,
                session.base_params;
                analysis_type=session.analysis_type,
                system_key=session.system_key,
                system_options=session.system_options,
                import_source=session.import_source,
                run_config=session.run_config,
                search_min=local_search_min,
                search_max=local_search_max,
                n_initial=n_initial,
                tol=tol,
                max_iter=max_iter,
                threaded_skeleton=threaded_skeleton,
                threaded_branches=threaded_branches
            )
        end
    catch err
        err isa InterruptException && rethrow()
        # Lock for consistency with the on_error callback above: threaded inner
        # workers may still be pushing when a top-level throw reaches here.
        lock(branch_error_lock) do
            push!(branch_errors, "P$(period) discovery at skeleton $(round(skeleton_param, digits=6)) failed: $(sprint(showerror, err))")
        end
        BranchResult[]
    end
    return (period=period, skeleton_param=skeleton_param, branches=branches, errors=branch_errors)
end

function _selection_discovery_candidate_sets_bounded(session::WorkbenchSession,
                                                     jobs,
                                                     local_config::ContinuationConfig,
                                                     local_search_min,
                                                     local_search_max,
                                                     seed_points::Vector{Vector{Float64}},
                                                     n_initial::Int,
                                                     tol::Float64,
                                                     max_iter::Int,
                                                     fd_step::Float64,
                                                     solver,
                                                     worker_count::Int)
    results = Vector{Any}(undef, length(jobs))
    isempty(jobs) && return results

    job_queue = Channel{Int}(length(jobs))
    for idx in eachindex(jobs)
        put!(job_queue, idx)
    end
    close(job_queue)

    tasks = map(1:worker_count) do _
        Threads.@spawn begin
            for idx in job_queue
                job = jobs[idx]
                results[idx] = _selection_discovery_candidate_set(
                    session,
                    local_config,
                    job.period,
                    job.skeleton_param,
                    local_search_min,
                    local_search_max,
                    seed_points,
                    n_initial,
                    tol,
                    max_iter,
                    fd_step,
                    solver;
                    threaded_skeleton=false,
                    threaded_branches=false
                )
            end
        end
    end
    fetch.(tasks)
    return results
end

function _discover_selection_branches(session::WorkbenchSession,
                                      selection,
                                      periods::Vector{Int},
                                      cont_config::ContinuationConfig;
                                      factor::Float64,
                                      newton_tol::Union{Nothing, Float64}=nothing,
                                      newton_max_iter::Union{Nothing, Int}=nothing,
                                      log::Union{Nothing, Function}=nothing)
    search_min = session.data["search_min"]
    search_max = session.data["search_max"]
    seed_points = _selection_seed_points(session, selection)
    local_search_min, local_search_max = _selection_search_bounds(search_min, search_max, selection, seed_points)
    local_config = _selection_discovery_config(cont_config, selection; factor=factor, newton_tol=newton_tol, newton_max_iter=newton_max_iter)
    signature_param_tol = _as_float(get(session.run_config, "signatureParamTol", 1e-2), 1e-2)
    signature_state_tol = _as_float(get(session.run_config, "signatureStateTol", session.system isa ContinuousODE ? 0.75 : 0.5), session.system isa ContinuousODE ? 0.75 : 0.5)
    max_branches_per_period = _as_int(get(session.run_config, "maxBranchesPerPeriod", 4), 4)
    n_initial = _as_int(get(session.run_config, "nInitial", session.system isa ContinuousODE ? 6 : 10), session.system isa ContinuousODE ? 6 : 10)
    tol = _as_float(get(session.run_config, "tol", session.system isa ContinuousODE ? 1e-6 : 1e-10), session.system isa ContinuousODE ? 1e-6 : 1e-10)
    max_iter = _as_int(get(session.run_config, "maxIter", session.system isa ContinuousODE ? 30 : 50), session.system isa ContinuousODE ? 30 : 50)
    fd_step = _as_float(get(session.run_config, "fdStep", 1e-6), 1e-6)
    threaded = _as_bool(get(session.run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1)
    solver = _session_solver(session)
    existing = isnothing(session.current_snapshot) ? BranchResult[] : [entry.branch for entry in session.current_snapshot.branches]
    discovered = BranchResult[]
    summary = Dict{String, Any}[]
    period_jobs = [(period=period, skeleton_params=_selection_skeleton_params(session, selection, period)) for period in periods]
    total_jobs = sum(length(item.skeleton_params) for item in period_jobs)
    max_discovery_workers = max(1, _as_int(get(session.run_config, "discoveryMaxConcurrentJobs", Threads.nthreads()), Threads.nthreads()))
    threaded_jobs = threaded && Threads.nthreads() > 1 && total_jobs > 1
    discovery_worker_count = threaded_jobs ? min(total_jobs, Threads.nthreads(), max_discovery_workers) : 1

    !isnothing(log) && log("Selection discovery started: periods=$(periods), factor=$(round(factor, digits=3)), ds=$(local_config.ds), dsmax=$(local_config.dsmax), dsmin=$(local_config.dsmin), seedPoints=$(length(seed_points)), searchMin=$(local_search_min), searchMax=$(local_search_max)")
    !isnothing(log) && log("Selection discovery execution plan: periods=$(length(period_jobs)), jobs=$(total_jobs), threadedJobs=$(threaded_jobs), workerCount=$(discovery_worker_count)")

    candidate_results = [Vector{Any}(undef, length(item.skeleton_params)) for item in period_jobs]
    if threaded_jobs
        flat_jobs = NamedTuple{(:period_idx, :skeleton_idx, :period, :skeleton_param), Tuple{Int, Int, Int, Float64}}[]
        for (period_idx, item) in enumerate(period_jobs)
            for (skeleton_idx, skeleton_param) in enumerate(item.skeleton_params)
                push!(flat_jobs, (period_idx=period_idx, skeleton_idx=skeleton_idx, period=item.period, skeleton_param=float(skeleton_param)))
            end
        end
        flat_results = _selection_discovery_candidate_sets_bounded(
            session,
            flat_jobs,
            local_config,
            local_search_min,
            local_search_max,
            seed_points,
            n_initial,
            tol,
            max_iter,
            fd_step,
            solver,
            discovery_worker_count
        )
        for idx in eachindex(flat_jobs)
            job = flat_jobs[idx]
            candidate_results[job.period_idx][job.skeleton_idx] = flat_results[idx]
        end
    else
        for (period_idx, item) in enumerate(period_jobs)
            threaded_branches = threaded && length(item.skeleton_params) <= 1
            for (skeleton_idx, skeleton_param) in enumerate(item.skeleton_params)
                candidate_results[period_idx][skeleton_idx] = _selection_discovery_candidate_set(
                    session,
                    local_config,
                    item.period,
                    skeleton_param,
                    local_search_min,
                    local_search_max,
                    seed_points,
                    n_initial,
                    tol,
                    max_iter,
                    fd_step,
                    solver;
                    threaded_skeleton=threaded,
                    threaded_branches=threaded_branches
                )
            end
        end
    end

    for (period_idx, item) in enumerate(period_jobs)
        period = item.period
        skeleton_params = item.skeleton_params
        candidate_sets = Vector{Vector{BranchResult}}()
        branch_errors = String[]
        for result in candidate_results[period_idx]
            push!(candidate_sets, result.branches)
            append!(branch_errors, result.errors)
        end

        candidates = _collect_distinct_period_branches(candidate_sets, max_branches_per_period, signature_param_tol, signature_state_tol)
        added = 0
        skipped_duplicates = 0
        skipped_degenerate = 0
        for branch in candidates
            # Keep only the genuinely period-N stretch: a discovered Pᴺ branch can
            # run far past its real window onto lower-period orbits. Drop it
            # entirely if no period-N point survives (it was a spurious high-period
            # alias of a lower-period orbit already present).
            trimmed = _trim_entry_to_period(session, branch)
            if isnothing(trimmed)
                skipped_degenerate += 1
                continue
            end
            if _is_duplicate_branch(trimmed, vcat(existing, discovered), signature_param_tol, signature_state_tol)
                skipped_duplicates += 1
                continue
            end
            push!(discovered, trimmed)
            added += 1
        end

        push!(summary, Dict(
            "mode" => "discover",
            "period" => period,
            "paramName" => String(first(session.system.param_names)),
            "fromParam" => selection.xMin,
            "toParam" => selection.xMax,
            "factor" => factor,
            "candidateCount" => length(candidates),
            "addedCount" => added,
            "skippedDuplicates" => skipped_duplicates,
            "skippedDegenerate" => skipped_degenerate,
            "seedPointCount" => length(seed_points),
            "skeletonParams" => copy(skeleton_params),
            "searchMin" => copy(local_search_min),
            "searchMax" => copy(local_search_max),
            "errors" => copy(branch_errors)
        ))
        !isnothing(log) && log("Selection discovery period P$(period): skeletonParams=$(skeleton_params), candidates=$(length(candidates)), added=$(added), skippedDuplicates=$(skipped_duplicates), skippedDegenerate=$(skipped_degenerate)$(isempty(branch_errors) ? "" : ", warnings=$(length(branch_errors))")")
        for message in branch_errors
            !isnothing(log) && log("Selection discovery warning P$(period): $(message)")
        end
    end

    return discovered, summary, local_config, local_search_min, local_search_max
end

function _preview_refinement_intervals(branch::BranchResult, selection; extend_only::Bool=false)
    return extend_only ? _branch_extension_intervals(branch, selection) : _branch_refinement_intervals(branch, selection)
end

function _oriented_refinement_interval(branch::BranchResult, from_param::Float64, to_param::Float64;
                                      param_tol::Float64=1e-10)
    lo, hi = min(from_param, to_param), max(from_param, to_param)
    bounds = _branch_param_bounds(branch)
    isnothing(bounds) && return (lo, hi)
    branch_lo, _ = bounds
    # Left extensions are represented as ascending ranges for UI/summary
    # consistency, but continuation should seed from the known branch edge and
    # march leftward into the uncovered interval.
    return hi <= branch_lo + param_tol ? (hi, lo) : (lo, hi)
end

function _preview_refined_segment(session::WorkbenchSession,
                                  branch::BranchResult,
                                  interval_selection,
                                  refine_config::RefinementConfig,
                                  search_min,
                                  search_max)
    reseed = ReseedConfig(
        enabled=_as_bool(get(session.run_config, "reseedEnabled", true), true),
        max_attempts=_as_int(get(session.run_config, "reseedMaxAttempts", 3), 3),
        n_skeleton_initial=_as_int(get(session.run_config, "reseedSkeletonInitial", 10), 10)
    )
    if session.system isa ContinuousODE
        return refine_branch(
            session.system,
            branch,
            refine_config;
            params=session.base_params,
            linked_param_indices=_session_linked_param_indices(session, branch),
            search_min=search_min,
            search_max=search_max,
            n_initial=_as_int(get(session.run_config, "nInitial", 8), 8),
            tol=_as_float(get(session.run_config, "tol", 1e-8), 1e-8),
            max_iter=_as_int(get(session.run_config, "maxIter", 40), 40),
            fd_step=_as_float(get(session.run_config, "fdStep", 1e-6), 1e-6),
            solver=_session_solver(session),
            reltol=_session_reltol(session),
            abstol=_session_abstol(session),
            reseed=reseed
        )
    end

    return refine_branch(
        session.system,
        branch,
        refine_config;
        params=session.base_params,
        linked_param_indices=_session_linked_param_indices(session, branch),
        reseed=reseed
    )
end

function _preview_refined_segments(session::WorkbenchSession,
                                   branch::BranchResult,
                                   intervals::Vector{Tuple{Float64, Float64}},
                                   selection,
                                   cont_config::ContinuationConfig,
                                   search_min,
                                   search_max;
                                   factor::Float64,
                                   newton_tol::Union{Nothing, Float64}=nothing,
                                   newton_max_iter::Union{Nothing, Int}=nothing,
                                   threaded_intervals::Bool=false)
    refine_configs = Vector{RefinementConfig}(undef, length(intervals))
    interval_payloads = Vector{NamedTuple{(:selection, :config), Tuple{NamedTuple{(:xMin, :xMax, :yMin, :yMax), Tuple{Float64, Float64, Float64, Float64}}, RefinementConfig}}}(undef, length(intervals))
    for (idx, (from_param, to_param)) in enumerate(intervals)
        oriented_from, oriented_to = _oriented_refinement_interval(branch, from_param, to_param)
        interval_selection = (xMin=oriented_from, xMax=oriented_to, yMin=selection.yMin, yMax=selection.yMax)
        refine_config = _manual_refinement_config(cont_config, interval_selection; factor=factor, newton_tol=newton_tol, newton_max_iter=newton_max_iter)
        refine_configs[idx] = refine_config
        interval_payloads[idx] = (selection=interval_selection, config=refine_config)
    end

    if threaded_intervals && Threads.nthreads() > 1 && length(interval_payloads) > 1
        tasks = map(eachindex(interval_payloads)) do idx
            payload = interval_payloads[idx]
            Threads.@spawn _preview_refined_segment(
                session,
                branch,
                payload.selection,
                payload.config,
                search_min,
                search_max
            )
        end
        return fetch.(tasks), refine_configs
    end

    refined_segments = BranchResult[]
    for payload in interval_payloads
        push!(refined_segments, _preview_refined_segment(
            session,
            branch,
            payload.selection,
            payload.config,
            search_min,
            search_max
        ))
    end
    return refined_segments, refine_configs
end

function _preview_refined_branch(session::WorkbenchSession,
                                 branch::BranchResult,
                                 selection,
                                 cont_config::ContinuationConfig,
                                 search_min,
                                 search_max;
                                 factor::Float64,
                                 newton_tol::Union{Nothing, Float64}=nothing,
                                 newton_max_iter::Union{Nothing, Int}=nothing,
                                 extend_only::Bool=false,
                                 threaded_intervals::Bool=false,
                                 log::Union{Nothing, Function}=nothing)
    intervals = _preview_refinement_intervals(branch, selection; extend_only=extend_only)
    isempty(intervals) && return nothing, nothing

    refined_segments, refine_configs = _preview_refined_segments(
        session,
        branch,
        intervals,
        selection,
        cont_config,
        search_min,
        search_max;
        factor=factor,
        newton_tol=newton_tol,
        newton_max_iter=newton_max_iter,
        threaded_intervals=threaded_intervals
    )

    refined_branch = _splice_refined_continuous_branches(branch, refined_segments)
    # A period-N continuation tracks a Pᴺ fixed point, which also exists at every
    # lower-period orbit — so extending/refining across a wide selection can run
    # the branch out of its real period-N window and onto period-d|N orbits. Trim
    # back to the genuinely period-N stretch; if none survives, treat it as "no
    # extension available" and keep the original entry unchanged.
    trimmed = _trim_entry_to_period(session, refined_branch)
    isnothing(trimmed) && return nothing, nothing
    refined_branch = trimmed
    first_config = first(refine_configs)
    summary = Dict(
        "mode" => extend_only ? "extend" : "refine",
        "period" => branch.period,
        "paramName" => String(branch.param_name),
        "fromParam" => minimum(first(interval) for interval in intervals),
        "toParam" => maximum(last(interval) for interval in intervals),
        "factor" => factor,
        "ds" => first_config.ds,
        "dsmax" => first_config.dsmax,
        "dsmin" => first_config.dsmin,
        "maxSteps" => maximum(config.max_steps for config in refine_configs),
        "intervalCount" => length(intervals),
        "intervals" => [Dict("from" => from_param, "to" => to_param) for (from_param, to_param) in intervals],
        "searchMin" => copy(search_min),
        "searchMax" => copy(search_max),
        "originalPoints" => length(_branch_points(branch)),
        "refinedPoints" => length(_branch_points(refined_branch))
    )
    !isnothing(log) && log("Preview $(extend_only ? "extension" : "refinement") period P$(branch.period): intervals=$(summary["intervals"]) factor=$(round(factor, digits=3)) ds=$(first_config.ds) dsmax=$(first_config.dsmax) dsmin=$(first_config.dsmin) maxSteps=$(summary["maxSteps"]) points $(summary["originalPoints"]) → $(summary["refinedPoints"])")
    return refined_branch, summary
end

function _preview_refinement_result(session::WorkbenchSession,
                                    entry::WorkbenchBranchEntry,
                                    selection,
                                    cont_config::ContinuationConfig,
                                    search_min,
                                    search_max;
                                    factor::Float64,
                                    newton_tol::Union{Nothing, Float64}=nothing,
                                    newton_max_iter::Union{Nothing, Int}=nothing,
                                    extend_existing_only::Bool=false,
                                    threaded_intervals::Bool=false,
                                    log::Union{Nothing, Function}=nothing)
    branch = entry.branch
    refined_branch, summary = _preview_refined_branch(
        session,
        branch,
        selection,
        cont_config,
        search_min,
        search_max;
        factor=factor,
        newton_tol=newton_tol,
        newton_max_iter=newton_max_iter,
        extend_only=extend_existing_only,
        threaded_intervals=threaded_intervals,
        log=log
    )
    isnothing(refined_branch) && return (matched=true, updated=false, period=branch.period, entry=entry, summary=nothing)

    summary["branchId"] = entry.id
    metadata = _branch_metadata_with_defaults(
        refined_branch;
        source="preview",
        parent_branch_id=entry.id,
        generation=get(entry.metadata, "generation", 0) + 1,
        config=cont_config,
        metadata=merge(copy(entry.metadata), Dict(
            "diagnostics" => _branch_diagnostics(refined_branch, cont_config),
            "selection" => Dict("xMin" => selection.xMin, "xMax" => selection.xMax, "yMin" => selection.yMin, "yMax" => selection.yMax),
            "refinementFactor" => factor,
            "extendExistingOnly" => extend_existing_only
        )),
        system=session.system,
        base_params=session.base_params,
        linked_param_indices=cont_config.linked_param_indices,
        solver=session.system isa ContinuousODE ? _session_solver(session) : nothing,
        reltol=_session_reltol(session),
        abstol=_session_abstol(session),
        diagnostic_max_points=_branch_diagnostic_max_points(session.system, session.run_config)
    )
    action_label = extend_existing_only ? "Extended" : "Refined"
    updated_entry = _branch_entry(refined_branch; source="preview", notes=vcat(entry.notes, ["$(action_label) over [$(round(selection.xMin, digits=4)), $(round(selection.xMax, digits=4))] × factor $(round(factor, digits=2))"]), metadata=metadata)
    return (matched=true, updated=true, period=branch.period, entry=updated_entry, summary=summary)
end

function _batch_periods(periods::Vector{Int}, skeleton_params::Vector{Float64}, run_config::Dict{String, Any})
    split_at = _as_int(get(run_config, "highPeriodSplitAt", 0), 0)
    max_branches = _as_int(get(run_config, "maxBranchesPerPeriod", 4), 4)
    if split_at <= 0 || maximum(periods) <= split_at
        return [(periods=periods, skeletons=skeleton_params, max_branches=max_branches)]
    end

    high_period_skeletons = _as_float_vector(get(run_config, "highPeriodSkeletons", nothing), [last(skeleton_params)])
    high_period_limit = _as_int(get(run_config, "highPeriodMaxBranchesPerPeriod", min(max_branches, 2)), min(max_branches, 2))
    low_periods = [p for p in periods if p <= split_at]
    high_periods = [p for p in periods if p > split_at]
    batches = NamedTuple[]
    !isempty(low_periods) && push!(batches, (periods=low_periods, skeletons=copy(skeleton_params), max_branches=max_branches))
    !isempty(high_periods) && push!(batches, (periods=high_periods, skeletons=copy(high_period_skeletons), max_branches=high_period_limit))
    return batches
end

_supports_analysis(spec::AbstractDict{<:AbstractString, <:Any}, analysis_type::String) = analysis_type in get(spec, "supportedAnalyses", String[])

function _resolve_param_index(sys::DynamicalSystem, run_config::Dict{String, Any})
    default_name = isempty(sys.param_names) ? "p1" : String(first(sys.param_names))
    param_name = Symbol(_as_string(get(run_config, "bifurcationParam", default_name), default_name))
    return something(findfirst(==(param_name), sys.param_names), 1)
end

function _explicit_search_bounds(run_config::Dict{String, Any})
    search_min = _as_float_vector(get(run_config, "searchMin", nothing), Float64[])
    search_max = _as_float_vector(get(run_config, "searchMax", nothing), Float64[])
    if !isempty(search_min) && !isempty(search_max)
        return search_min, search_max
    end
    return nothing, nothing
end

function _derive_search_bounds(sys::ContinuousODE, bf::BruteForceResult)
    map_dim = size(bf.points, 2)
    x_lo = minimum(bf.points[:, 1]) - 5.0
    x_hi = maximum(bf.points[:, 1]) + 5.0
    search_min = map_dim >= 2 ? [x_lo, minimum(bf.points[:, 2]) - 2.0] : [x_lo]
    search_max = map_dim >= 2 ? [x_hi, maximum(bf.points[:, 2]) + 2.0] : [x_hi]
    return search_min, search_max
end

function _derive_search_bounds(sys::DiscreteMap, run_config::Dict{String, Any})
    search_min, search_max = _explicit_search_bounds(run_config)
    if !isnothing(search_min)
        return search_min, search_max
    end
    return fill(-3.0, sys.dim), fill(3.0, sys.dim)
end

function _suggestion_scan_steps(run_config::Dict{String, Any})
    explicit_steps = _as_int(get(run_config, "suggestionSteps", 0), 0)
    explicit_steps > 0 && return clamp(explicit_steps, 16, 160)
    base_steps = _as_int(get(run_config, "bfSteps", 120), 120)
    return clamp(ceil(Int, base_steps / 3), 24, 80)
end

_suggestion_period_precision(sys::DiscreteMap, run_config::Dict{String, Any}) = _as_float(get(run_config, "suggestionPrecision", 1e-4), 1e-4)
_suggestion_period_precision(sys::ContinuousODE, run_config::Dict{String, Any}) = _as_float(get(run_config, "suggestionPrecision", 1e-3), 1e-3)

function _scan_periodicity(sys::DiscreteMap,
                           base_params::Vector{Float64},
                           run_config::Dict{String, Any};
                           param_index::Int,
                           linked_param_indices::Vector{Int}=Int[],
                           param_values::Vector{Float64},
                           max_period::Int,
                           precision::Float64)
    iterations = max(_as_int(get(run_config, "bfIterations", 180), 180), max_period + 20)
    transient = clamp(min(_as_int(get(run_config, "bfTransient", 120), 120), iterations - max_period), 10, iterations - max_period)
    initial_point = zeros(SVector{sys.dim, Float64})
    detected_periods = Int[]

    for param_value in param_values
        local_params = _inject_param(base_params, param_index, param_value, linked_param_indices)
        result = _detect_discrete_map_period(sys, local_params, initial_point, transient, max_period, precision, Inf)
        push!(detected_periods, result.period)
    end

    return detected_periods
end

function _scan_periodicity(sys::ContinuousODE,
                           base_params::Vector{Float64},
                           run_config::Dict{String, Any};
                           param_index::Int,
                           linked_param_indices::Vector{Int}=Int[],
                           param_values::Vector{Float64},
                           max_period::Int,
                           precision::Float64)
    solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
    transient = clamp(min(_as_int(get(run_config, "bfTransient", 80), 80), 80), 8, 80)
    reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
    abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
    detected_periods = Int[]

    for param_value in param_values
        local_params = _inject_param(base_params, param_index, param_value, linked_param_indices)
        result = _detect_continuous_poincare_period(sys, local_params;
            initial_point=copy(sys.default_initial_state),
            transient=transient,
            max_period=max_period,
            precision=precision,
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            projected=true,
            min_crossing_time=1e-6
        )
        push!(detected_periods, result.period)
    end

    return detected_periods
end

function _matching_period_segments(param_values::Vector{Float64},
                                   detected_periods::Vector{Int},
                                   requested_periods::Vector{Int})
    segments = NamedTuple{(:period, :param_min, :param_max, :midpoint, :support, :width), Tuple{Int, Float64, Float64, Float64, Int, Float64}}[]
    idx = 1
    while idx <= length(param_values)
        period = detected_periods[idx]
        if !(period in requested_periods)
            idx += 1
            continue
        end

        stop_idx = idx
        while stop_idx < length(param_values) && detected_periods[stop_idx + 1] == period
            stop_idx += 1
        end

        pmin = param_values[idx]
        pmax = param_values[stop_idx]
        push!(segments, (
            period=period,
            param_min=pmin,
            param_max=pmax,
            midpoint=(pmin + pmax) / 2,
            support=stop_idx - idx + 1,
            width=abs(pmax - pmin)
        ))
        idx = stop_idx + 1
    end

    return segments
end

function _fallback_skeleton_params(param_values::Vector{Float64}, requested_periods::Vector{Int}; max_suggestions::Int=6)
    isempty(param_values) && return Float64[]
    if length(param_values) == 1
        return [first(param_values)]
    end

    count = clamp(max(length(requested_periods), 3), 1, max_suggestions)
    if count == 1
        return [(first(param_values) + last(param_values)) / 2]
    end

    return collect(range(first(param_values), last(param_values), length=count + 2))[2:end-1]
end

function _select_suggested_skeleton_params(param_values::Vector{Float64},
                                           detected_periods::Vector{Int},
                                           requested_periods::Vector{Int};
                                           max_suggestions::Int=6)
    segments = _matching_period_segments(param_values, detected_periods, requested_periods)
    isempty(segments) && return _fallback_skeleton_params(param_values, requested_periods; max_suggestions=max_suggestions), typeof(segments)(), "fallback"

    selected = eltype(segments)[]
    seen = Set{Tuple{Int, Float64, Float64}}()

    for period in requested_periods
        period_segments = sort(
            filter(segment -> segment.period == period, segments);
            by=segment -> (-segment.support, -segment.width, segment.param_min)
        )
        isempty(period_segments) && continue
        best = first(period_segments)
        key = (best.period, best.param_min, best.param_max)
        if !(key in seen)
            push!(selected, best)
            push!(seen, key)
        end
    end

    remaining = sort(
        [segment for segment in segments if !((segment.period, segment.param_min, segment.param_max) in seen)];
        by=segment -> (-segment.support, -segment.width, segment.period, segment.param_min)
    )
    for segment in remaining
        length(selected) >= max_suggestions && break
        push!(selected, segment)
    end

    values = sort(unique(round.(Float64[segment.midpoint for segment in selected]; digits=6)))
    isempty(values) && return _fallback_skeleton_params(param_values, requested_periods; max_suggestions=max_suggestions), typeof(segments)(), "fallback"
    return values, selected, "period-scan"
end

function _suggest_skeleton_params(sys::DynamicalSystem,
                                  base_params::Vector{Float64},
                                  run_config::Dict{String, Any})
    requested_periods = sort(unique(filter(>(0), _as_int_vector(get(run_config, "periods", [1, 2]), [1, 2]))))
    isempty(requested_periods) && (requested_periods = [1, 2])
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    param_min = _as_float(get(run_config, "paramMin", 0.0), 0.0)
    param_max = _as_float(get(run_config, "paramMax", 1.0), 1.0)
    param_values = collect(range(param_min, param_max, length=_suggestion_scan_steps(run_config)))
    max_period = max(maximum(requested_periods), 2)
    precision = _suggestion_period_precision(sys, run_config)
    detected_periods = _scan_periodicity(
        sys,
        base_params,
        run_config;
        param_index=param_index,
        linked_param_indices=linked_param_indices,
        param_values=param_values,
        max_period=max_period,
        precision=precision
    )
    values, matches, source = _select_suggested_skeleton_params(param_values, detected_periods, requested_periods)

    return Dict(
        "values" => values,
        "source" => source,
        "requestedPeriods" => requested_periods,
        "scanSteps" => length(param_values),
        "matches" => [
            Dict(
                "period" => item.period,
                "paramMin" => item.param_min,
                "paramMax" => item.param_max,
                "midpoint" => item.midpoint,
                "support" => item.support,
                "width" => item.width
            )
            for item in matches
        ]
    )
end

function _suggest_skeleton_params_from_payload(payload::Dict{String, Any})
    analysis_type = _as_string(get(payload, "analysisType", "atlas"), "atlas")
    analysis_type in ("atlas", "continuation", "skeleton") || error("Skeleton-parameter suggestions are available only for atlas, continuation, or skeleton analyses.")

    system_key = _as_string(get(payload, "systemKey", "vilnius"), "vilnius")
    system_options = _plain(get(payload, "systemOptions", Dict{String, Any}()))
    run_config = _plain(get(payload, "runConfig", Dict{String, Any}()))
    spec = _workbench_system_spec(system_key)
    run_config = _sanitize_workbench_run_config(spec, run_config)
    sys, _ = _instantiate_workbench_system(system_key, system_options)
    default_params = get(spec["analysisDefaults"], "analysisParams", Dict{String, Any}())
    merged_run_config = _merge_workbench_run_config(spec["analysisDefaults"], run_config)
    base_params = _resolve_base_params(sys, get(merged_run_config, "analysisParams", Dict{String, Any}()), default_params)
    return _suggest_skeleton_params(sys, base_params, merged_run_config)
end

function _workbench_skeleton_cache_resolver(analysis_type::AbstractString,
                                            system_key::AbstractString,
                                            system_options::AbstractDict{<:AbstractString, <:Any},
                                            import_source::AbstractDict{<:AbstractString, <:Any},
                                            base_params::Vector{Float64},
                                            run_config::Dict{String, Any})
    return function (period::Int, skeleton_param::Real; kwargs...)
        solver_name = haskey(kwargs, :solver) ? _workbench_solver_name(kwargs[:solver]) : ""
        return _workbench_skeleton_cache_payload(
            system_key,
            system_options,
            import_source,
            base_params,
            run_config,
            [period],
            float(skeleton_param);
            analysis_type=analysis_type,
            search_min=get(kwargs, :search_min, nothing),
            search_max=get(kwargs, :search_max, nothing),
            seed_points=get(kwargs, :seed_points, nothing),
            n_initial=_as_int(get(kwargs, :n_initial, 0), 0),
            tol=_as_float(get(kwargs, :tol, 0.0), 0.0),
            max_iter=_as_int(get(kwargs, :max_iter, 0), 0),
            fd_step=haskey(kwargs, :fd_step) ? _as_float(get(kwargs, :fd_step, nothing), 0.0) : nothing,
            solver_name=solver_name,
            reltol=haskey(kwargs, :reltol) ? _as_float(get(kwargs, :reltol, nothing), 0.0) : nothing,
            abstol=haskey(kwargs, :abstol) ? _as_float(get(kwargs, :abstol, nothing), 0.0) : nothing,
            initial_point=get(kwargs, :initial_point, nothing),
            tmax=haskey(kwargs, :tmax) && !isnothing(get(kwargs, :tmax, nothing)) ? _as_float(get(kwargs, :tmax, nothing), 0.0) : nothing,
            min_crossing_time=haskey(kwargs, :min_crossing_time) ? _as_float(get(kwargs, :min_crossing_time, nothing), 0.0) : nothing,
            threaded=_as_bool(get(kwargs, :threaded, false), false)
        )
    end
end

function _matching_workbench_cache_targets(payload::Dict{String, Any})
    analysis_type = _as_string(get(payload, "analysisType", "atlas"), "atlas")
    system_key = _as_string(get(payload, "systemKey", "vilnius"), "vilnius")
    system_options = _plain(get(payload, "systemOptions", Dict{String, Any}()))
    run_config = _plain(get(payload, "runConfig", Dict{String, Any}()))
    spec = _workbench_system_spec(system_key)
    run_config = _sanitize_workbench_run_config(spec, run_config)
    sys, resolved_options = _instantiate_workbench_system(system_key, system_options)
    import_source = _jsonish_dict(get(spec, "importSource", Dict{String, Any}()))
    default_params = get(spec["analysisDefaults"], "analysisParams", Dict{String, Any}())
    merged_run_config = _merge_workbench_run_config(spec["analysisDefaults"], run_config)
    base_params = _resolve_base_params(sys, get(merged_run_config, "analysisParams", Dict{String, Any}()), default_params)
    result_key = _workbench_result_key(analysis_type, system_key, resolved_options, import_source, base_params, merged_run_config)
    result_file = _workbench_result_path(result_key, analysis_type, system_key)
    param_index = _resolve_param_index(sys, merged_run_config)
    explicit_search_min, explicit_search_max = _explicit_search_bounds(merged_run_config)
    initial_point_override = _workbench_optional_initial_point_override(merged_run_config)
    resolved_initial_point = _workbench_initial_point_override(sys, merged_run_config)

    skeleton_expected = Dict(
        "cacheType" => "skeleton",
        "analysisType" => analysis_type,
        "systemKey" => system_key,
        "systemOptions" => _plain(resolved_options),
        "importSource" => _workbench_import_fingerprint(import_source),
        "implementation" => _workbench_implementation_fingerprint(),
        "baseParams" => collect(Float64, base_params),
        "runConfigSubset" => Dict(
            "bifurcationParam" => _as_string(get(merged_run_config, "bifurcationParam", ""), ""),
            "linkedBifurcationParams" => _plain(get(merged_run_config, "linkedBifurcationParams", String[])),
            "reuseNeighborSeeds" => _as_bool(get(merged_run_config, "reuseNeighborSeeds", false), false),
            "threaded" => _as_bool(get(merged_run_config, "threaded", false), false)
        ),
        "initialPoint" => isnothing(initial_point_override) ? nothing : collect(Float64, initial_point_override),
        "nInitial" => _as_int(get(merged_run_config, "nInitial", 0), 0),
        "tol" => _as_float(get(merged_run_config, "tol", 0.0), 0.0),
        "maxIter" => _as_int(get(merged_run_config, "maxIter", 0), 0),
        "threadedSkeleton" => _as_bool(get(merged_run_config, "threaded", false), false)
    )

    if sys isa ContinuousODE
        solver_obj = _workbench_solver(sys, _as_string(get(merged_run_config, "solver", "auto"), "auto"), base_params)
        skeleton_expected["fdStep"] = _as_float(get(merged_run_config, "fdStep", 1e-6), 1e-6)
        skeleton_expected["solver"] = _workbench_solver_name(solver_obj)
        skeleton_expected["reltol"] = _as_float(get(merged_run_config, "reltol", 1e-8), 1e-8)
        skeleton_expected["abstol"] = _as_float(get(merged_run_config, "abstol", 1e-8), 1e-8)
        skeleton_expected["tmax"] = haskey(merged_run_config, "tmax") && !isnothing(get(merged_run_config, "tmax", nothing)) ? _as_float(get(merged_run_config, "tmax", nothing), 0.0) : nothing
        skeleton_expected["minCrossingTime"] = _as_float(get(merged_run_config, "minCrossingTime", 1e-6), 1e-6)
    end

    if analysis_type == "skeleton"
        search_min = isnothing(explicit_search_min) ? _as_float_vector(get(merged_run_config, "searchMin", fill(-3.0, state_dim(sys))), fill(-3.0, state_dim(sys))) : collect(Float64, explicit_search_min)
        search_max = isnothing(explicit_search_max) ? _as_float_vector(get(merged_run_config, "searchMax", fill(3.0, state_dim(sys))), fill(3.0, state_dim(sys))) : collect(Float64, explicit_search_max)
        skeleton_param = _as_float(get(merged_run_config, "skeletonParam", base_params[param_index]), base_params[param_index])
        skeleton_expected["periods"] = sort(unique(filter(>(0), _as_int_vector(get(merged_run_config, "periods", [1]), [1]))))
        skeleton_expected["paramValue"] = skeleton_param
        skeleton_expected["searchMin"] = search_min
        skeleton_expected["searchMax"] = search_max
    end

    grid_files = String[]
    grid_expected = Dict{String, Any}()
    if analysis_type == "brute_force"
        bf_config = BruteForceConfig(
            param_min=_as_float(get(merged_run_config, "paramMin", 0.0), 0.0),
            param_max=_as_float(get(merged_run_config, "paramMax", 1.0), 1.0),
            param_steps=_as_int(get(merged_run_config, "bfSteps", 160), 160),
            iterations=_as_int(get(merged_run_config, "bfIterations", 260), 260),
            transient=_as_int(get(merged_run_config, "bfTransient", 200), 200),
            param_index=param_index,
            fixed_params=copy(base_params),
            linked_param_indices=_resolve_linked_param_indices(sys, merged_run_config, param_index),
            min_crossing_time=_workbench_min_crossing_time(merged_run_config)
        )
        solver = sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(merged_run_config, "solver", "auto"), "auto"), base_params) : nothing
        grid_spec = _brute_force_grid_cache_spec(
            sys,
            system_key,
            resolved_options,
            import_source,
            base_params,
            bf_config;
            run_config=merged_run_config,
            initial_point=copy(resolved_initial_point),
            solver=solver,
            reltol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "reltol", 1e-8), 1e-8) : nothing,
            abstol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "abstol", 1e-8), 1e-8) : nothing
        )
        grid_expected = Dict{String, Any}(grid_spec["familyMetadata"])
        grid_files = _matching_grid_cache_files(grid_expected; cache_type="sample", analysis_type="brute_force")
    elseif analysis_type == "bifurcation_map"
        length(sys.param_names) >= 2 || error("2D bifurcation maps require a system with at least two parameters.")
        a_param = Symbol(_as_string(get(merged_run_config, "mapAParam", String(first(sys.param_names))), String(first(sys.param_names))))
        b_param = Symbol(_as_string(get(merged_run_config, "mapBParam", length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))), length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))))
        a_index = something(findfirst(==(a_param), sys.param_names), 1)
        b_index = something(findfirst(==(b_param), sys.param_names), min(length(sys.param_names), 2))
        a_linked = _resolve_map_linked_param_indices(sys, merged_run_config, "mapALinkedParams", a_index, b_index)
        b_linked = _resolve_map_linked_param_indices(sys, merged_run_config, "mapBLinkedParams", b_index, a_index)
        map_bailout_enabled = _as_bool(get(merged_run_config, "mapDivergenceBailout", false), false)
        raw_cutoff = get(merged_run_config, "mapAmplitudeCutoff", nothing)
        parsed_cutoff = try
            isnothing(raw_cutoff) ? 500.0 : _as_float(raw_cutoff, 500.0)
        catch
            500.0
        end
        map_cutoff_value = isfinite(parsed_cutoff) && parsed_cutoff > 0.0 ? parsed_cutoff : 500.0
        seed_settings = _map_seed_settings_from_run_config(merged_run_config)
        neighbor_tile_size_a = haskey(merged_run_config, "mapNeighborTileSizeA") ? something(_optional_nonnegative_int(get(merged_run_config, "mapNeighborTileSizeA", nothing), "mapNeighborTileSizeA"), 0) : 0
        neighbor_tile_size_b = haskey(merged_run_config, "mapNeighborTileSizeB") ? something(_optional_nonnegative_int(get(merged_run_config, "mapNeighborTileSizeB", nothing), "mapNeighborTileSizeB"), 0) : 0
        map_cfg = BifurcationMapConfig(
            a_min=_as_float(get(merged_run_config, "mapAMin", 0.0), 0.0),
            a_max=_as_float(get(merged_run_config, "mapAMax", 1.0), 1.0),
            a_steps=_as_int(get(merged_run_config, "mapASteps", 30), 30),
            b_min=_as_float(get(merged_run_config, "mapBMin", 0.0), 0.0),
            b_max=_as_float(get(merged_run_config, "mapBMax", 1.0), 1.0),
            b_steps=_as_int(get(merged_run_config, "mapBSteps", 30), 30),
            a_index=a_index,
            b_index=b_index,
            a_linked_param_indices=a_linked,
            b_linked_param_indices=b_linked,
            max_period=_as_int(get(merged_run_config, "mapMaxPeriod", 8), 8),
            precision=_as_float(get(merged_run_config, "mapPrecision", 1e-4), 1e-4),
            iterations=_as_int(get(merged_run_config, "mapIterations", 240), 240),
            base_params=copy(base_params),
            divergence_cutoff=map_bailout_enabled ? map_cutoff_value : Inf,
            reuse_neighbor_seeds=seed_settings.reuse_neighbor_seeds,
            neighbor_transient=seed_settings.neighbor_transient,
            neighbor_tile_size_a=neighbor_tile_size_a,
            neighbor_tile_size_b=neighbor_tile_size_b,
            lyapunov_enabled=_as_bool(get(merged_run_config, "mapLyapunovEnabled", false), false),
            lyapunov_iterations=_as_int(get(merged_run_config, "mapLyapunovIterations", 0), 0),
            lyapunov_transient=haskey(merged_run_config, "mapLyapunovTransient") ? _optional_nonnegative_int(get(merged_run_config, "mapLyapunovTransient", nothing), "mapLyapunovTransient") : nothing,
            lyapunov_perturbation=_as_float(get(merged_run_config, "mapLyapunovPerturbation", 1e-8), 1e-8),
            lyapunov_neutral_tolerance=_as_float(get(merged_run_config, "mapLyapunovNeutralTolerance", 1e-3), 1e-3),
            min_crossing_time=_workbench_min_crossing_time(merged_run_config),
            adaptive_refinement_enabled=_as_bool(get(merged_run_config, "mapAdaptiveRefinement", false), false),
            adaptive_refinement_max_depth=_as_int(get(merged_run_config, "mapAdaptiveMaxDepth", 1), 1),
            adaptive_refinement_budget=_as_int(get(merged_run_config, "mapAdaptiveBudget", 0), 0),
            adaptive_refinement_min_confidence=_as_float(get(merged_run_config, "mapAdaptiveMinConfidence", 0.0), 0.0),
            adaptive_refinement_confidence_delta=_as_float(get(merged_run_config, "mapAdaptiveConfidenceDelta", 0.0), 0.0)
        )
        solver = sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(merged_run_config, "solver", "auto"), "auto"), base_params) : nothing
        grid_spec = _bifurcation_map_grid_cache_spec(
            sys,
            system_key,
            resolved_options,
            import_source,
            base_params,
            map_cfg;
            run_config=merged_run_config,
            initial_point=sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing,
            solver=solver,
            reltol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "reltol", 1e-8), 1e-8) : nothing,
            abstol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "abstol", 1e-8), 1e-8) : nothing
        )
        grid_expected = Dict{String, Any}(grid_spec["familyMetadata"])
        grid_files = _matching_grid_cache_files(grid_expected; cache_type="grid", analysis_type="bifurcation_map")
    elseif analysis_type == "lyapunov_field"
        length(sys.param_names) >= 2 || error("Lyapunov fields require a system with at least two parameters.")
        a_param = Symbol(_as_string(get(merged_run_config, "mapAParam", String(first(sys.param_names))), String(first(sys.param_names))))
        b_param = Symbol(_as_string(get(merged_run_config, "mapBParam", length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))), length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))))
        a_index = something(findfirst(==(a_param), sys.param_names), 1)
        b_index = something(findfirst(==(b_param), sys.param_names), min(length(sys.param_names), 2))
        a_linked = _resolve_map_linked_param_indices(sys, merged_run_config, "mapALinkedParams", a_index, b_index)
        b_linked = _resolve_map_linked_param_indices(sys, merged_run_config, "mapBLinkedParams", b_index, a_index)
        map_bailout_enabled = _as_bool(get(merged_run_config, "mapDivergenceBailout", false), false)
        raw_cutoff = get(merged_run_config, "mapAmplitudeCutoff", nothing)
        parsed_cutoff = try
            isnothing(raw_cutoff) ? 500.0 : _as_float(raw_cutoff, 500.0)
        catch
            500.0
        end
        map_cutoff_value = isfinite(parsed_cutoff) && parsed_cutoff > 0.0 ? parsed_cutoff : 500.0
        raw_map_initial_point = get(merged_run_config, "mapInitialPoint", nothing)
        map_initial_point = if isnothing(raw_map_initial_point)
            sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing
        else
            parsed = _as_float_vector(raw_map_initial_point, Float64[])
            isempty(parsed) ? (sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing) : parsed
        end
        field_cfg = BifurcationMapConfig(
            a_min=_as_float(get(merged_run_config, "mapAMin", 0.0), 0.0),
            a_max=_as_float(get(merged_run_config, "mapAMax", 1.0), 1.0),
            a_steps=_as_int(get(merged_run_config, "mapASteps", 30), 30),
            b_min=_as_float(get(merged_run_config, "mapBMin", 0.0), 0.0),
            b_max=_as_float(get(merged_run_config, "mapBMax", 1.0), 1.0),
            b_steps=_as_int(get(merged_run_config, "mapBSteps", 30), 30),
            a_index=a_index,
            b_index=b_index,
            a_linked_param_indices=a_linked,
            b_linked_param_indices=b_linked,
            max_period=max(_as_int(get(merged_run_config, "mapMaxPeriod", 8), 8), 1),
            precision=_as_float(get(merged_run_config, "mapPrecision", 1e-4), 1e-4),
            iterations=max(_as_int(get(merged_run_config, "mapIterations", 240), 240), 2),
            base_params=copy(base_params),
            divergence_cutoff=map_bailout_enabled ? map_cutoff_value : Inf,
            lyapunov_enabled=true,
            lyapunov_iterations=_as_int(get(merged_run_config, "mapLyapunovIterations", 0), 0),
            lyapunov_transient=haskey(merged_run_config, "mapLyapunovTransient") ? _optional_nonnegative_int(get(merged_run_config, "mapLyapunovTransient", nothing), "mapLyapunovTransient") : nothing,
            lyapunov_perturbation=_as_float(get(merged_run_config, "mapLyapunovPerturbation", 1e-8), 1e-8),
            lyapunov_neutral_tolerance=_as_float(get(merged_run_config, "mapLyapunovNeutralTolerance", 1e-3), 1e-3),
            min_crossing_time=_workbench_min_crossing_time(merged_run_config)
        )
        solver = sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(merged_run_config, "solver", "auto"), "auto"), base_params) : nothing
        grid_spec = _lyapunov_field_grid_cache_spec(
            sys,
            system_key,
            resolved_options,
            import_source,
            base_params,
            field_cfg;
            run_config=merged_run_config,
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
            solver=solver,
            reltol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "reltol", 1e-8), 1e-8) : nothing,
            abstol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "abstol", 1e-8), 1e-8) : nothing
        )
        grid_expected = Dict{String, Any}(grid_spec["familyMetadata"])
        grid_files = _matching_grid_cache_files(grid_expected; cache_type="grid", analysis_type="lyapunov_field")
    elseif analysis_type == "basins"
        x_index = sys isa ContinuousODE ? clamp(_as_int(get(merged_run_config, "basinsXIndex", 1), 1), 1, sys.dim) : 1
        y_index = sys isa ContinuousODE ? clamp(_as_int(get(merged_run_config, "basinsYIndex", 2), 2), 1, sys.dim) : 2
        basins_cfg = BasinsConfig(
            bif_param=_as_float(get(merged_run_config, "basinsBifParam", base_params[param_index]), base_params[param_index]),
            max_period=_as_int(get(merged_run_config, "basinsMaxPeriod", sys isa ContinuousODE ? 6 : 8), sys isa ContinuousODE ? 6 : 8),
            precision=_as_float(get(merged_run_config, "basinsPrecision", sys isa ContinuousODE ? 1e-3 : 1e-4), sys isa ContinuousODE ? 1e-3 : 1e-4),
            iterations=_as_int(get(merged_run_config, "bfIterations", sys isa ContinuousODE ? 120 : 260), sys isa ContinuousODE ? 120 : 260),
            x_min=_as_float(get(merged_run_config, "gridXMin", -2.0), -2.0),
            x_max=_as_float(get(merged_run_config, "gridXMax", 2.0), 2.0),
            x_steps=_as_int(get(merged_run_config, "gridXSteps", 40), 40),
            y_min=_as_float(get(merged_run_config, "gridYMin", -2.0), -2.0),
            y_max=_as_float(get(merged_run_config, "gridYMax", 2.0), 2.0),
            y_steps=_as_int(get(merged_run_config, "gridYSteps", 40), 40),
            fixed_params=copy(base_params),
            param_index=param_index,
            min_crossing_time=_workbench_min_crossing_time(merged_run_config),
            x_index=x_index,
            y_index=y_index,
            ic_template=sys isa ContinuousODE ? copy(sys.default_initial_state) : Float64[]
        )
        solver = sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(merged_run_config, "solver", "auto"), "auto"), base_params) : nothing
        grid_spec = _basins_grid_cache_spec(
            sys,
            system_key,
            resolved_options,
            import_source,
            base_params,
            basins_cfg;
            run_config=merged_run_config,
            solver=solver,
            reltol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "reltol", 1e-8), 1e-8) : nothing,
            abstol=sys isa ContinuousODE ? _as_float(get(merged_run_config, "abstol", 1e-8), 1e-8) : nothing
        )
        grid_expected = Dict{String, Any}(grid_spec["familyMetadata"])
        grid_files = _matching_grid_cache_files(grid_expected; cache_type="grid", analysis_type="basins")
    end

    return Dict(
        "resultFiles" => [result_file],
        "skeletonFiles" => _matching_skeleton_cache_files(skeleton_expected),
        "skeletonExpected" => skeleton_expected,
        "gridFiles" => grid_files,
        "gridExpected" => grid_expected
    )
end

function _clear_workbench_cache(payload::Dict{String, Any}; scope::AbstractString="matching")
    if scope == "all"
        result_files = _workbench_cache_files(_workbench_result_dir())
        skeleton_files = _workbench_cache_files(_workbench_skeleton_cache_dir())
        grid_files = _workbench_cache_files(_workbench_grid_cache_dir())
    elseif scope == "matching"
        targets = _matching_workbench_cache_targets(payload)
        result_files = get(targets, "resultFiles", String[])
        skeleton_files = get(targets, "skeletonFiles", String[])
        grid_files = get(targets, "gridFiles", String[])
    else
        error("Unknown cache clear scope '$scope'.")
    end

    removed_results = _remove_files(result_files)
    removed_skeletons = _remove_files(skeleton_files)
    removed_grids = _remove_files(grid_files)
    return Dict(
        "scope" => String(scope),
        "removedResultFiles" => removed_results,
        "removedSkeletonFiles" => removed_skeletons,
        "removedGridFiles" => removed_grids,
        "removedResultCount" => length(removed_results),
        "removedSkeletonCount" => length(removed_skeletons),
        "removedGridCount" => length(removed_grids),
        "removedCount" => length(removed_results) + length(removed_skeletons) + length(removed_grids)
    )
end

function _branch_entries_for_snapshot(branches::Vector{BranchResult},
                                      snapshot_id::String,
                                      source::String,
                                      config::ContinuationConfig;
                                      system::Union{Nothing, DynamicalSystem}=nothing,
                                      base_params::Union{Nothing, AbstractVector}=nothing,
                                      solver=nothing,
                                      reltol::Float64=1e-8,
                                      abstol::Float64=1e-8,
                                      trim_to_minimal_period::Bool=false,
                                      diagnostic_max_points::Int=0)
    entries = WorkbenchBranchEntry[]
    for branch in branches
        branch_for_entry = branch
        trim_diag = nothing
        # Trimming period-N branches to their minimal period drops lower-period
        # alias segments (and can drop a whole branch). It is opt-in for plain
        # continuation so the default render shows the full continued curve; the
        # atlas path uses its own `_atlas_branch_entries_for_snapshot`. `system`
        # and `base_params` are still required for branch diagnostics below, so
        # gate the trim on its own flag rather than on their presence.
        if trim_to_minimal_period && !isnothing(system) && !isnothing(base_params)
            diag_ref = Ref{Any}(nothing)
            trimmed = if system isa ContinuousODE
                _trim_branch_to_period(
                    system,
                    branch,
                    base_params,
                    config.linked_param_indices;
                    solver=isnothing(solver) ? Tsit5() : solver,
                    reltol=reltol,
                    abstol=abstol,
                    trim_diagnostics=diag_ref
                )
            else
                _trim_branch_to_period(
                    system,
                    branch,
                    base_params,
                    config.linked_param_indices;
                    trim_diagnostics=diag_ref
                )
            end
            trim_diag = diag_ref[]
            isnothing(trimmed) && continue
            branch_for_entry = trimmed
        end
        metadata = _branch_metadata_with_defaults(
            branch_for_entry;
            source=source,
            snapshot_id=snapshot_id,
            generation=source == "initial" ? 0 : 1,
            config=config,
            metadata=Dict("period" => branch_for_entry.period, "minimalPeriodTrim" => trim_diag),
            system=system,
            base_params=base_params,
            linked_param_indices=config.linked_param_indices,
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            diagnostic_max_points=diagnostic_max_points
        )
        push!(entries, _branch_entry(branch_for_entry; source=source, metadata=metadata))
    end
    return entries
end

function _atlas_branch_entries_for_snapshot(result::AtlasResult, snapshot_id::String,
                                            config::ContinuationConfig,
                                            sys::DynamicalSystem,
                                            base_params::Vector{Float64};
                                            solver=nothing,
                                            reltol::Float64=1e-8,
                                            abstol::Float64=1e-8,
                                            diagnostic_max_points::Int=0)
    window_lookup = Dict(window.id => window for window in result.windows)
    entries = WorkbenchBranchEntry[]
    for record in result.branch_records
        # Drop the lower-period stretch from every Pᴺ branch: continuation traces a
        # `Fᴺ(x) = x` curve, which also passes through every Pᵈ orbit (d | N), so a
        # period-N atlas branch can drift onto a period-1/period-2 curve at the
        # window edges. Without trimming, the spurious tail renders on top of the
        # genuine lower-period branch with the wrong color (e.g. blue P2 painting
        # over the green P1 fixed-point line). `_trim_branch_to_period` returns
        # `nothing` when the entire branch is a lower-period alias — in which case
        # we drop it entirely.
        trim_diag_ref = Ref{Any}(nothing)
        trimmed = if sys isa ContinuousODE
            _trim_branch_to_period(sys, record.branch, base_params,
                                   copy(config.linked_param_indices);
                                   solver=solver, reltol=reltol, abstol=abstol,
                                   trim_diagnostics=trim_diag_ref)
        else
            _trim_branch_to_period(sys, record.branch, base_params,
                                   copy(config.linked_param_indices);
                                   trim_diagnostics=trim_diag_ref)
        end
        isnothing(trimmed) && continue
        branch = trimmed
        source = _as_string(get(record.diagnostics, "source", "atlas-initial"), "atlas-initial")
        window = get(window_lookup, record.window_id, nothing)
        metadata = _branch_metadata_with_defaults(
            branch;
            source=source,
            snapshot_id=snapshot_id,
            generation=0,
            config=config,
            metadata=merge(copy(record.diagnostics), Dict(
                "period" => branch.period,
                "windowId" => record.window_id,
                "coverageScore" => record.coverage_score,
                "seedParam" => record.seed_param,
                "reconConfidence" => isnothing(window) ? nothing : window.mean_confidence,
                "attemptId" => get(record.diagnostics, "attemptIndex", nothing),
                "minimalPeriodTrim" => trim_diag_ref[]
            )),
            system=sys,
            base_params=base_params,
            linked_param_indices=config.linked_param_indices,
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            diagnostic_max_points=diagnostic_max_points
        )
        push!(entries, _branch_entry(branch; source=source, metadata=metadata))
    end
    return entries
end

function _discrete_candidate_branches(sys::DiscreteMap, cont_config::ContinuationConfig, period::Int,
                                      skeleton_param::Float64,
                                      base_params::Vector{Float64};
                                      analysis_type::AbstractString="atlas",
                                      system_key::AbstractString="",
                                      system_options::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                      import_source::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                      run_config::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                      search_min::Vector{Float64},
                                      search_max::Vector{Float64},
                                      n_initial::Int,
                                      tol::Float64,
                                      max_iter::Int,
                                      initial_point::Union{Nothing, AbstractVector}=nothing,
                                      threaded_skeleton::Bool=false,
                                      threaded_branches::Bool=false)
    local_params = _inject_param(base_params, cont_config.param_index, skeleton_param)
    seed_points = isnothing(initial_point) ? nothing : [collect(Float64, initial_point)]
    cache_info = _workbench_skeleton_cache_payload(
        system_key,
        system_options,
        import_source,
        base_params,
        Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(run_config)),
        [period],
        skeleton_param;
        analysis_type=analysis_type,
        search_min=search_min,
        search_max=search_max,
        seed_points=seed_points,
        initial_point=initial_point,
        n_initial=n_initial,
        tol=tol,
        max_iter=max_iter,
        threaded=threaded_skeleton
    )
    seeds = find_periodic_skeleton(
        sys,
        [period],
        skeleton_param;
        n_initial=n_initial,
        search_min=search_min,
        search_max=search_max,
        seed_points=seed_points,
        params=local_params,
        param_index=cont_config.param_index,
        tol=tol,
        max_iter=max_iter,
        threaded=threaded_skeleton,
        cache_file=get(cache_info, "file", nothing),
        cache_metadata=get(cache_info, "metadata", Dict{String, Any}()),
        cache_enabled=get(cache_info, "enabled", true)
    )

    if threaded_branches && Threads.nthreads() > 1 && length(seeds) > 1
        tasks = map(seeds) do seed
            Threads.@spawn continuation_branch(sys, cont_config, period; initial_point=seed.point, params=local_params)
        end
        return fetch.(tasks)
    end

    [continuation_branch(sys, cont_config, period; initial_point=seed.point, params=local_params) for seed in seeds]
end

function _discrete_period_branches(sys::DiscreteMap,
                                   cont_config::ContinuationConfig,
                                   period::Int,
                                   skeleton_params::Vector{Float64},
                                   base_params::Vector{Float64},
                                   run_config::Dict{String, Any};
                                   analysis_type::AbstractString="atlas",
                                   system_key::AbstractString="",
                                   system_options::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                   import_source::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}(),
                                   search_min::Vector{Float64},
                                   search_max::Vector{Float64},
                                   n_initial::Int,
                                   tol::Float64,
                                   max_iter::Int,
                                   max_branches_per_period::Int,
                                   signature_param_tol::Float64,
                                   signature_state_tol::Float64,
                                   initial_point::Union{Nothing, AbstractVector}=nothing,
                                   threaded_skeleton::Bool=false,
                                   threaded_branches::Bool=false)
    candidate_sets = Vector{Vector{BranchResult}}()

    for batch in _batch_periods([period], skeleton_params, run_config)
        for skeleton_param in batch.skeletons
            push!(candidate_sets, _discrete_candidate_branches(
                sys,
                cont_config,
                period,
                float(skeleton_param),
                base_params;
                analysis_type=analysis_type,
                system_key=system_key,
                system_options=system_options,
                import_source=import_source,
                run_config=run_config,
                search_min=search_min,
                search_max=search_max,
                n_initial=n_initial,
                tol=tol,
                max_iter=max_iter,
                initial_point=initial_point,
                threaded_skeleton=threaded_skeleton,
                threaded_branches=threaded_branches
            ))
        end
    end

    return _collect_distinct_period_branches(
        candidate_sets,
        max_branches_per_period,
        signature_param_tol,
        signature_state_tol
    )
end

function _run_continuation_analysis(sys::DynamicalSystem,
                                    system_key::AbstractString,
                                    system_options::AbstractDict{<:AbstractString, <:Any},
                                    spec::Dict{String, Any},
                                    import_source::AbstractDict{<:AbstractString, <:Any},
                                    base_params::Vector{Float64},
                                    run_config::Dict{String, Any};
                                    log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    initial_point = _workbench_initial_point_override(sys, run_config)
    cont_config = ContinuationConfig(
        p_min=_as_float(get(run_config, "paramMin", 0.0), 0.0),
        p_max=_as_float(get(run_config, "paramMax", 1.0), 1.0),
        ds=_as_float(get(run_config, "ds", 0.01), 0.01),
        dsmax=_as_float(get(run_config, "dsmax", 0.05), 0.05),
        dsmin=_as_float(get(run_config, "dsmin", 1e-6), 1e-6),
        max_steps=_as_int(get(run_config, "maxSteps", 600), 600),
        newton_tol=_as_float(get(run_config, "newtonTol", 1e-8), 1e-8),
        newton_max_iter=_as_int(get(run_config, "newtonMaxIter", 30), 30),
        detect_bifurcation=_as_int(get(run_config, "detectBifurcation", 1), 1),
        param_index=param_index,
        linked_param_indices=linked_param_indices,
        a=_as_float(get(run_config, "palcAggressiveness", 0.5), 0.5),
        ode_jacobian_method=_ode_jacobian_method_from_run_config(run_config)
    )
    periods = sort(unique(_as_int_vector(get(run_config, "periods", [1, 2]), [1, 2])))
    skeleton_params = sort(unique(_as_float_vector(get(run_config, "skeletonParams", [base_params[param_index]]), [base_params[param_index]])))
    isempty(periods) && error("Choose at least one period for continuation.")
    isempty(skeleton_params) && error("Provide at least one skeleton parameter value.")

    search_min, search_max = if sys isa ContinuousODE
        explicit_min, explicit_max = _explicit_search_bounds(run_config)
        if isnothing(explicit_min)
            _as_float_vector(get(run_config, "searchMin", fill(-3.0, state_dim(sys))), fill(-3.0, state_dim(sys))),
            _as_float_vector(get(run_config, "searchMax", fill(3.0, state_dim(sys))), fill(3.0, state_dim(sys)))
        else
            explicit_min, explicit_max
        end
    else
        _derive_search_bounds(sys, run_config)
    end
    solver = sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params) : nothing
    reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
    abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)

    branches = if sys isa ContinuousODE
        continuation_branches(
            sys,
            cont_config,
            periods;
            skeleton_params=skeleton_params,
            params=_inject_param(base_params, cont_config.param_index, first(skeleton_params), cont_config.linked_param_indices),
            search_min=search_min,
            search_max=search_max,
            n_initial=_as_int(get(run_config, "nInitial", 6), 6),
            tol=_as_float(get(run_config, "tol", 1e-6), 1e-6),
            max_iter=_as_int(get(run_config, "maxIter", 30), 30),
            fd_step=_as_float(get(run_config, "fdStep", 1e-6), 1e-6),
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            max_branches_per_period=_as_int(get(run_config, "maxBranchesPerPeriod", 4), 4),
            reuse_neighbor_seeds=_as_bool(get(run_config, "reuseNeighborSeeds", true), true),
            signature_param_tol=_as_float(get(run_config, "signatureParamTol", 1e-2), 1e-2),
            signature_state_tol=_as_float(get(run_config, "signatureStateTol", 0.75), 0.75),
            initial_point=copy(initial_point),
            threaded=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
            skeleton_cache_resolver=_workbench_skeleton_cache_resolver("continuation", system_key, system_options, import_source, base_params, run_config),
            on_error=isnothing(log) ? nothing : (msg -> log("WARNING: $(msg)"))
        )
    else
        reduce(vcat, [
            _discrete_period_branches(
                sys,
                cont_config,
                period,
                skeleton_params,
                base_params,
                run_config;
                analysis_type="continuation",
                system_key=system_key,
                system_options=system_options,
                import_source=import_source,
                search_min=search_min,
                search_max=search_max,
                n_initial=_as_int(get(run_config, "nInitial", 10), 10),
                tol=_as_float(get(run_config, "tol", 1e-10), 1e-10),
                max_iter=_as_int(get(run_config, "maxIter", 50), 50),
                max_branches_per_period=_as_int(get(run_config, "maxBranchesPerPeriod", 4), 4),
                signature_param_tol=_as_float(get(run_config, "signatureParamTol", 1e-2), 1e-2),
                signature_state_tol=_as_float(get(run_config, "signatureStateTol", 0.5), 0.5),
                initial_point=copy(initial_point),
                threaded_skeleton=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
                threaded_branches=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1)
            )
            for period in periods
        ]; init=BranchResult[])
    end

    snapshot_id = string(uuid4())
    entries = _branch_entries_for_snapshot(
        branches,
        snapshot_id,
        "initial",
        cont_config;
        system=sys,
        base_params=base_params,
        solver=solver,
        reltol=reltol,
        abstol=abstol,
        trim_to_minimal_period=_as_bool(get(run_config, "trimToMinimalPeriod", false), false),
        diagnostic_max_points=_branch_diagnostic_max_points(sys, run_config)
    )
    snapshot = WorkbenchSnapshot(snapshot_id, "Initial continuation", entries, now(), Dict{String, Any}[])
    return Dict(
        "cont_config" => cont_config,
        "search_min" => search_min,
        "search_max" => search_max,
        "periods" => periods,
        "skeleton_params" => skeleton_params
    ), snapshot
end

function _run_atlas_analysis(sys::DynamicalSystem,
                             system_key::AbstractString,
                             system_options::AbstractDict{<:AbstractString, <:Any},
                             spec::Dict{String, Any},
                             import_source::AbstractDict{<:AbstractString, <:Any},
                             base_params::Vector{Float64},
                             run_config::Dict{String, Any};
                             log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    initial_point = _workbench_initial_point_override(sys, run_config)
    !isnothing(log) && log("Atlas analysis started: bifurcation parameter index=$(param_index), parameter window=[$(_as_float(get(run_config, "paramMin", 0.0), 0.0)), $(_as_float(get(run_config, "paramMax", 1.0), 1.0))]")

    # Auto-scale brute-force resolution to the highest requested period.
    # Hénon's period-N stable windows shrink ~1/N² along the cascade, so we need
    # roughly 30 × max_period samples to resolve narrow windows like P16. Users
    # who explicitly request more keep their value; users who'd otherwise miss the
    # high-period windows get a friendly auto-bump and a log notice.
    user_bf_steps = _as_int(get(run_config, "bfSteps", 160), 160)
    requested_periods = sort(unique(_as_int_vector(get(run_config, "periods", [1, 2]), [1, 2])))
    max_requested_period = isempty(requested_periods) ?
        _as_int(get(run_config, "atlasMaxPeriod", 4), 4) : maximum(requested_periods)
    recommended_bf_steps = max(160, 30 * max_requested_period)
    auto_bf_steps = max(user_bf_steps, recommended_bf_steps)
    if !isnothing(log) && auto_bf_steps > user_bf_steps
        log("Atlas auto-scaled brute-force steps $(user_bf_steps) → $(auto_bf_steps) for max requested period $(max_requested_period) (high-period windows can be narrower than the brute-force step).")
    end

    bf_config = BruteForceConfig(
        param_min=_as_float(get(run_config, "paramMin", 0.0), 0.0),
        param_max=_as_float(get(run_config, "paramMax", 1.0), 1.0),
        param_steps=auto_bf_steps,
        iterations=_as_int(get(run_config, "bfIterations", 260), 260),
        transient=_as_int(get(run_config, "bfTransient", 200), 200),
        param_index=param_index,
        fixed_params=copy(base_params),
        linked_param_indices=linked_param_indices
    )
    cont_config = ContinuationConfig(
        p_min=bf_config.param_min,
        p_max=bf_config.param_max,
        ds=_as_float(get(run_config, "ds", 0.01), 0.01),
        dsmax=_as_float(get(run_config, "dsmax", 0.05), 0.05),
        dsmin=_as_float(get(run_config, "dsmin", 1e-6), 1e-6),
        max_steps=_as_int(get(run_config, "maxSteps", 600), 600),
        newton_tol=_as_float(get(run_config, "newtonTol", 1e-8), 1e-8),
        newton_max_iter=_as_int(get(run_config, "newtonMaxIter", 30), 30),
        detect_bifurcation=_as_int(get(run_config, "detectBifurcation", 1), 1),
        param_index=param_index,
        linked_param_indices=linked_param_indices,
        a=_as_float(get(run_config, "palcAggressiveness", 0.5), 0.5),
        ode_jacobian_method=_ode_jacobian_method_from_run_config(run_config)
    )
    periods = sort(unique(_as_int_vector(get(run_config, "periods", [1, 2]), [1, 2])))
    isempty(periods) && error("Choose at least one period for atlas recovery.")

    atlas_config = AtlasConfig(
        max_period=_as_int(get(run_config, "atlasMaxPeriod", maximum(periods)), maximum(periods)),
        periods=copy(periods),
        brute_force=bf_config,
        continuation=cont_config,
        recon_steps=max(
            _as_int(get(run_config, "atlasReconSteps", max(24, ceil(Int, bf_config.param_steps / 2))), max(24, ceil(Int, bf_config.param_steps / 2))),
            recommended_bf_steps  # ensure atlas recon resolves narrow high-period windows
        ),
        recon_precision=_as_float(get(run_config, "atlasReconPrecision", sys isa ContinuousODE ? 1e-3 : 1e-4), sys isa ContinuousODE ? 1e-3 : 1e-4),
        adaptive_recon=_as_bool(get(run_config, "atlasAdaptiveRecon", false), false),
        adaptive_recon_max_samples=_as_int(get(run_config, "atlasAdaptiveReconMaxSamples", 24), 24),
        adaptive_recon_max_depth=_as_int(get(run_config, "atlasAdaptiveReconMaxDepth", 1), 1),
        adaptive_recon_confidence_threshold=_as_float(get(run_config, "atlasAdaptiveReconConfidenceThreshold", 0.35), 0.35),
        adaptive_recon_closure_gradient_factor=_as_float(get(run_config, "atlasAdaptiveReconClosureGradientFactor", 0.75), 0.75),
        window_min_support=_as_int(get(run_config, "atlasWindowMinSupport", 3), 3),
        window_merge_gap=_as_int(get(run_config, "atlasWindowMergeGap", 1), 1),
        seed_points_per_window=_as_int(get(run_config, "atlasSeedPointsPerWindow", 4), 4),
        seed_box_padding=_as_float(get(run_config, "atlasSeedBoxPadding", 0.15), 0.15),
        skeleton_retry_budget=_as_int(get(run_config, "atlasSkeletonRetryBudget", 3), 3),
        continuation_retry_budget=_as_int(get(run_config, "atlasContinuationRetryBudget", 3), 3),
        max_refinement_depth=_as_int(get(run_config, "atlasMaxRefinementDepth", 2), 2),
        max_total_windows=_as_int(get(run_config, "atlasMaxTotalWindows", 64), 64),
        max_total_branches=_as_int(get(run_config, "atlasMaxTotalBranches", 128), 128),
        coverage_threshold=_as_float(get(run_config, "atlasCoverageThreshold", 0.75), 0.75),
        branch_switching=_as_bool(get(run_config, "atlasBranchSwitching", false), false),
        branch_switching_max_special_points=_as_int(get(run_config, "atlasBranchSwitchingMaxSpecialPoints", 4), 4),
        branch_switching_max_branches=_as_int(get(run_config, "atlasBranchSwitchingMaxBranches", 4), 4),
        branch_switching_window_fraction=_as_float(get(run_config, "atlasBranchSwitchingWindowFraction", 0.08), 0.08),
        branch_switching_perturbation_scale=_as_float(get(run_config, "atlasBranchSwitchingPerturbationScale", 1e-3), 1e-3),
        branch_switching_max_steps=_as_int(get(run_config, "atlasBranchSwitchingMaxSteps", 120), 120),
        branch_switching_max_seed_candidates=_as_int(get(run_config, "atlasBranchSwitchingMaxSeedCandidates", 6), 6),
        reuse_neighbor_seeds=_as_bool(get(run_config, "reuseNeighborSeeds", false), false),
        neighbor_seed_max_entries=_as_int(get(run_config, "atlasNeighborSeedMaxEntries", 64), 64),
        neighbor_seed_max_distance_fraction=_as_float(get(run_config, "atlasNeighborSeedMaxDistanceFraction", 0.15), 0.15),
        neighbor_seed_max_points=_as_int(get(run_config, "atlasNeighborSeedMaxPoints", 8), 8),
        threaded=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
        cache_enabled=_as_bool(get(run_config, "fileCache", true), true),
        time_budget_s=haskey(run_config, "atlasTimeBudget") ? _as_float(run_config["atlasTimeBudget"]) : nothing,
        reseed=ReseedConfig(
            enabled=_as_bool(get(run_config, "reseedEnabled", true), true),
            max_attempts=_as_int(get(run_config, "reseedMaxAttempts", 3), 3),
            n_skeleton_initial=_as_int(get(run_config, "reseedSkeletonInitial", 10), 10)
        )
    )

    solver_obj = sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params) : nothing
    started_ns = time_ns()
    atlas_result = if sys isa ContinuousODE
        continuation_atlas(
            sys,
            atlas_config;
            initial_point=copy(initial_point),
            params=copy(base_params),
            solver=solver_obj,
            reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
            abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
            min_crossing_time=_as_float(get(run_config, "minCrossingTime", 1e-6), 1e-6),
            log=log,
            cache_enabled=atlas_config.cache_enabled
        )
    else
        continuation_atlas(
            sys,
            atlas_config;
            initial_point=copy(initial_point),
            params=copy(base_params),
            log=log,
            cache_enabled=atlas_config.cache_enabled
        )
    end
    !isnothing(log) && log("Atlas analysis complete: $(length(atlas_result.branch_records)) branch record(s), $(length(atlas_result.windows)) window(s), $(length(atlas_result.gaps)) gap(s) in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")

    search_min, search_max = if sys isa ContinuousODE
        explicit_min, explicit_max = _explicit_search_bounds(run_config)
        isnothing(explicit_min) ? _derive_search_bounds(sys, atlas_result.brute_force) : (explicit_min, explicit_max)
    else
        _derive_search_bounds(sys, run_config)
    end

    snapshot_id = string(uuid4())
    entries = _atlas_branch_entries_for_snapshot(
        atlas_result, snapshot_id, cont_config, sys, base_params;
        solver=solver_obj,
        reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
        abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
        diagnostic_max_points=_branch_diagnostic_max_points(sys, run_config)
    )
    snapshot = WorkbenchSnapshot(snapshot_id, "Initial atlas", entries, now(), Dict{String, Any}[])
    return Dict(
        "brute_force" => atlas_result.brute_force,
        "atlas_result" => atlas_result,
        "cont_config" => cont_config,
        "search_min" => search_min,
        "search_max" => search_max,
        "periods" => periods,
        "coverage_summary" => atlas_result.coverage_summary,
        "diagnostics" => atlas_result.diagnostics
    ), snapshot
end

function _run_bruteforce_analysis(sys::DynamicalSystem,
                                  system_key::AbstractString,
                                  system_options::AbstractDict{<:AbstractString, <:Any},
                                  import_source::AbstractDict{<:AbstractString, <:Any},
                                  base_params::Vector{Float64},
                                  run_config::Dict{String, Any};
                                  log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    initial_point = _workbench_initial_point_override(sys, run_config)
    !isnothing(log) && log("Brute-force analysis started: bifurcation parameter index=$(param_index), parameter window=[$(_as_float(get(run_config, "paramMin", 0.0), 0.0)), $(_as_float(get(run_config, "paramMax", 1.0), 1.0))]")
    bf_config = BruteForceConfig(
        param_min=_as_float(get(run_config, "paramMin", 0.0), 0.0),
        param_max=_as_float(get(run_config, "paramMax", 1.0), 1.0),
        param_steps=_as_int(get(run_config, "bfSteps", 160), 160),
        iterations=_as_int(get(run_config, "bfIterations", 260), 260),
        transient=_as_int(get(run_config, "bfTransient", 200), 200),
        param_index=param_index,
        fixed_params=copy(base_params),
        linked_param_indices=linked_param_indices,
        min_crossing_time=_workbench_min_crossing_time(run_config)
    )
    !isempty(linked_param_indices) && !isnothing(log) && log("Linked brute-force sweep parameters: $(String.(sys.param_names[linked_param_indices]))")
    started_ns = time_ns()
    result, diagnostics = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
        abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
        cache_spec = _brute_force_grid_cache_spec(
            sys,
            system_key,
            system_options,
            import_source,
            base_params,
            bf_config;
            run_config=run_config,
            initial_point=copy(initial_point),
            solver=solver,
            reltol=reltol,
            abstol=abstol
        )
        _cached_brute_force_diagram(
            sys,
            bf_config,
            cache_spec;
            initial_point=copy(initial_point),
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            log=log
        )
    else
        cache_spec = _brute_force_grid_cache_spec(sys, system_key, system_options, import_source, base_params, bf_config; run_config=run_config, initial_point=copy(initial_point))
        _cached_brute_force_diagram(sys, bf_config, cache_spec; initial_point=copy(initial_point), log=log)
    end
    !isnothing(log) && log("Brute-force analysis complete: $(length(result.params)) recorded points in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("brute_force" => result, "diagnostics" => Dict("gridCache" => diagnostics)), nothing
end

function _run_bruteforce_analysis(sys::DynamicalSystem, base_params::Vector{Float64}, run_config::Dict{String, Any};
                                  log::Union{Nothing, Function}=nothing)
    return _run_bruteforce_analysis(sys, "ad_hoc:$(replace(sys.name, ' ' => '_'))", Dict{String, Any}(), Dict{String, Any}(), base_params, run_config; log=log)
end

function _run_lyapunov_analysis(sys::DynamicalSystem,
                                base_params::Vector{Float64},
                                run_config::Dict{String, Any};
                                log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    divergence_enabled = _as_bool(get(run_config, "mapDivergenceBailout", false), false)
    raw_cutoff = get(run_config, "mapAmplitudeCutoff", nothing)
    parsed_cutoff = try
        isnothing(raw_cutoff) ? 500.0 : _as_float(raw_cutoff, 500.0)
    catch
        500.0
    end
    divergence_cutoff = divergence_enabled && isfinite(parsed_cutoff) && parsed_cutoff > 0.0 ? parsed_cutoff : Inf
    cfg = LyapunovConfig(
        param_min=_as_float(get(run_config, "paramMin", 0.0), 0.0),
        param_max=_as_float(get(run_config, "paramMax", 1.0), 1.0),
        param_steps=_as_int(get(run_config, "lyapunovSteps", 160), 160),
        param_index=param_index,
        linked_param_indices=linked_param_indices,
        fixed_params=copy(base_params),
        transient=_as_int(get(run_config, "lyapunovTransient", 180), 180),
        iterations=_as_int(get(run_config, "lyapunovIterations", 240), 240),
        perturbation=_as_float(get(run_config, "lyapunovPerturbation", 1e-8), 1e-8),
        neutral_tolerance=_as_float(get(run_config, "lyapunovNeutralTolerance", 1e-3), 1e-3),
        divergence_cutoff=haskey(run_config, "lyapunovDivergenceCutoff") && !isnothing(get(run_config, "lyapunovDivergenceCutoff", nothing)) ?
            _as_float(get(run_config, "lyapunovDivergenceCutoff", nothing), divergence_cutoff) : divergence_cutoff,
        min_crossing_time=_workbench_min_crossing_time(run_config)
    )
    !isnothing(log) && log("Lyapunov analysis started: parameter index=$(param_index), samples=$(cfg.param_steps + 1), iterations=$(cfg.iterations), transient=$(cfg.transient)")
    !isempty(linked_param_indices) && !isnothing(log) && log("Linked Lyapunov sweep parameters: $(String.(sys.param_names[linked_param_indices]))")
    started_ns = time_ns()
    result = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        lyapunov_diagram(
            sys,
            cfg;
            initial_point=copy(sys.default_initial_state),
            solver=solver,
            reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
            abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8)
        )
    else
        initial_point = hasproperty(sys, :default_initial_state) ? getproperty(sys, :default_initial_state) : zeros(Float64, sys.dim)
        lyapunov_diagram(sys, cfg; initial_point=collect(Float64, initial_point))
    end
    !isnothing(log) && log("Lyapunov analysis complete: $(length(result.params)) samples in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("lyapunov_diagram" => result), nothing
end

function _run_lyapunov_field_analysis(sys::DynamicalSystem,
                                      system_key::AbstractString,
                                      system_options::AbstractDict{<:AbstractString, <:Any},
                                      import_source::AbstractDict{<:AbstractString, <:Any},
                                      base_params::Vector{Float64},
                                      run_config::Dict{String, Any};
                                      log::Union{Nothing, Function}=nothing)
    length(sys.param_names) >= 2 || error("Lyapunov fields require a system with at least two parameters.")
    a_param = Symbol(_as_string(get(run_config, "mapAParam", String(first(sys.param_names))), String(first(sys.param_names))))
    b_param = Symbol(_as_string(get(run_config, "mapBParam", length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))), length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))))
    a_index = something(findfirst(==(a_param), sys.param_names), 1)
    b_index = something(findfirst(==(b_param), sys.param_names), min(length(sys.param_names), 2))
    a_index != b_index || error("Choose two distinct parameter axes for the Lyapunov field.")
    a_linked = _resolve_map_linked_param_indices(sys, run_config, "mapALinkedParams", a_index, b_index)
    b_linked = _resolve_map_linked_param_indices(sys, run_config, "mapBLinkedParams", b_index, a_index)
    isempty(intersect(a_linked, b_linked)) || error("A linked Lyapunov-field parameter cannot also be linked to the other axis.")
    map_bailout_enabled = _as_bool(get(run_config, "mapDivergenceBailout", false), false)
    raw_map_cutoff = get(run_config, "mapAmplitudeCutoff", nothing)
    parsed_map_cutoff = try
        isnothing(raw_map_cutoff) ? 500.0 : _as_float(raw_map_cutoff, 500.0)
    catch
        500.0
    end
    map_cutoff_value = isfinite(parsed_map_cutoff) && parsed_map_cutoff > 0.0 ? parsed_map_cutoff : 500.0
    map_divergence_cutoff = map_bailout_enabled ? map_cutoff_value : Inf
    raw_map_initial_point = get(run_config, "mapInitialPoint", nothing)
    map_initial_point = if isnothing(raw_map_initial_point)
        sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing
    else
        parsed = _as_float_vector(raw_map_initial_point, Float64[])
        isempty(parsed) ? (sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing) : parsed
    end
    cfg = BifurcationMapConfig(
        a_min=_as_float(get(run_config, "mapAMin", 0.0), 0.0),
        a_max=_as_float(get(run_config, "mapAMax", 1.0), 1.0),
        a_steps=_as_int(get(run_config, "mapASteps", 30), 30),
        b_min=_as_float(get(run_config, "mapBMin", 0.0), 0.0),
        b_max=_as_float(get(run_config, "mapBMax", 1.0), 1.0),
        b_steps=_as_int(get(run_config, "mapBSteps", 30), 30),
        a_index=a_index,
        b_index=b_index,
        a_linked_param_indices=a_linked,
        b_linked_param_indices=b_linked,
        max_period=max(_as_int(get(run_config, "mapMaxPeriod", 8), 8), 1),
        precision=_as_float(get(run_config, "mapPrecision", 1e-4), 1e-4),
        iterations=max(_as_int(get(run_config, "mapIterations", 240), 240), 2),
        base_params=copy(base_params),
        divergence_cutoff=map_divergence_cutoff,
        lyapunov_enabled=true,
        lyapunov_iterations=_as_int(get(run_config, "mapLyapunovIterations", 0), 0),
        lyapunov_transient=haskey(run_config, "mapLyapunovTransient") ? _optional_nonnegative_int(get(run_config, "mapLyapunovTransient", nothing), "mapLyapunovTransient") : nothing,
        lyapunov_perturbation=_as_float(get(run_config, "mapLyapunovPerturbation", 1e-8), 1e-8),
        lyapunov_neutral_tolerance=_as_float(get(run_config, "mapLyapunovNeutralTolerance", 1e-3), 1e-3),
        min_crossing_time=_workbench_min_crossing_time(run_config)
    )
    _validate_direct_lyapunov_field_config(cfg)
    !isnothing(log) && log("Lyapunov field started: axes=($(_axis_sweep_label(sys, a_index, a_linked)), $(_axis_sweep_label(sys, b_index, b_linked))), grid=$(cfg.a_steps + 1)x$(cfg.b_steps + 1), iterations=$(_map_lyapunov_iterations(cfg)), transient=$(_map_lyapunov_transient(cfg))")
    started_ns = time_ns()
    result, diagnostics = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
        abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
        cache_spec = _lyapunov_field_grid_cache_spec(
            sys,
            system_key,
            system_options,
            import_source,
            base_params,
            cfg;
            run_config=run_config,
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
            solver=solver,
            reltol=reltol,
            abstol=abstol
        )
        _grid_cached_lyapunov_field(
            sys,
            cfg,
            cache_spec;
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            log=log
        )
    else
        cache_spec = _lyapunov_field_grid_cache_spec(
            sys,
            system_key,
            system_options,
            import_source,
            base_params,
            cfg;
            run_config=run_config,
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point)
        )
        _grid_cached_lyapunov_field(sys, cfg, cache_spec; initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point), log=log)
    end
    !isnothing(log) && log("Lyapunov field complete in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("lyapunov_field" => result, "diagnostics" => Dict("gridCache" => diagnostics)), nothing
end

function _run_codim2_analysis(sys::DynamicalSystem,
                              system_key::AbstractString,
                              system_options::AbstractDict{<:AbstractString, <:Any},
                              import_source::AbstractDict{<:AbstractString, <:Any},
                              base_params::Vector{Float64},
                              run_config::Dict{String, Any};
                              log::Union{Nothing, Function}=nothing)
    length(sys.param_names) >= 2 || error("Codim-2 curves require a system with at least two parameters.")

    map_data, _ = _run_bifurcation_map_analysis(sys, system_key, system_options, import_source, base_params, run_config; log=log)
    map_result = map_data["bifurcation_map"]

    a_param = Symbol(_as_string(get(run_config, "mapAParam", String(first(sys.param_names))), String(first(sys.param_names))))
    b_param = Symbol(_as_string(get(run_config, "mapBParam", length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))), length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))))
    a_index = something(findfirst(==(a_param), sys.param_names), 1)
    b_index = something(findfirst(==(b_param), sys.param_names), min(length(sys.param_names), 2))
    a_index != b_index || error("Choose two distinct parameter axes for codim-2 tracing.")
    a_linked = _resolve_map_linked_param_indices(sys, run_config, "mapALinkedParams", a_index, b_index)
    b_linked = _resolve_map_linked_param_indices(sys, run_config, "mapBLinkedParams", b_index, a_index)
    isempty(intersect(a_linked, b_linked)) || error("A linked codim-2 parameter cannot also be linked to the other axis.")

    cont_config = ContinuationConfig(
        p_min=_as_float(get(run_config, "mapAMin", 0.0), 0.0),
        p_max=_as_float(get(run_config, "mapAMax", 1.0), 1.0),
        ds=_as_float(get(run_config, "ds", 0.01), 0.01),
        dsmax=_as_float(get(run_config, "dsmax", 0.05), 0.05),
        dsmin=_as_float(get(run_config, "dsmin", 1e-6), 1e-6),
        max_steps=_as_int(get(run_config, "maxSteps", 600), 600),
        newton_tol=_as_float(get(run_config, "newtonTol", 1e-8), 1e-8),
        newton_max_iter=_as_int(get(run_config, "newtonMaxIter", 30), 30),
        detect_bifurcation=_as_int(get(run_config, "detectBifurcation", 1), 1),
        param_index=a_index,
        linked_param_indices=a_linked,
        a=_as_float(get(run_config, "palcAggressiveness", 0.5), 0.5),
        ode_jacobian_method=_ode_jacobian_method_from_run_config(run_config)
    )
    periods = sort(unique(_as_int_vector(get(run_config, "codim2Periods", [1]), [1])))
    isempty(periods) && error("Choose at least one period for codim-2 tracing.")

    tracking_tolerance = haskey(run_config, "codim2TrackingTolerance") && !isnothing(get(run_config, "codim2TrackingTolerance", nothing)) ?
        _as_float(get(run_config, "codim2TrackingTolerance", nothing), 0.0) : nothing
    anchor_second = haskey(run_config, "codim2AnchorSecond") && !isnothing(get(run_config, "codim2AnchorSecond", nothing)) ?
        _as_float(get(run_config, "codim2AnchorSecond", nothing), 0.0) : nothing
    cfg = Codim2Config(
        continuation=cont_config,
        second_min=_as_float(get(run_config, "mapBMin", 0.0), 0.0),
        second_max=_as_float(get(run_config, "mapBMax", 1.0), 1.0),
        second_steps=_as_int(get(run_config, "mapBSteps", 30), 30),
        second_param_index=b_index,
        second_linked_param_indices=b_linked,
        fixed_params=copy(base_params),
        bifurcation_kind=Symbol(_as_string(get(run_config, "codim2Kind", "pd"), "pd")),
        endpoint_margin=_as_float(get(run_config, "codim2EndpointMargin", 0.0), 0.0),
        tracking_tolerance=tracking_tolerance,
        tracking_mode=Symbol(_as_string(get(run_config, "codim2TrackingMode", "nearest"), "nearest")),
        anchor_second=anchor_second,
        anchor_candidate_index=_as_int(get(run_config, "codim2AnchorCandidateIndex", 1), 1),
        diagnostics_max_points=haskey(run_config, "codim2DiagnosticsMaxPoints") && !isnothing(get(run_config, "codim2DiagnosticsMaxPoints", nothing)) ?
            _as_int(get(run_config, "codim2DiagnosticsMaxPoints", 200), 200) : 200,
        fallback_to_stability_flips=_as_bool(get(run_config, "codim2FallbackToStabilityFlips", true), true),
        threaded=_as_bool(get(run_config, "threaded", false), false)
    )
    !isnothing(log) && log("Codim-2 tracing started: periods=$(periods), primary=$(String(sys.param_names[a_index])), secondary=$(String(sys.param_names[b_index])), base_map=$(length(map_result.a_grid))x$(length(map_result.b_grid))")
    started_ns = time_ns()
    curves = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
        abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
        [codim2_curve(
            sys,
            cfg,
            period;
            initial_point=copy(sys.default_initial_state),
            params=copy(base_params),
            solver=solver,
            reltol=reltol,
            abstol=abstol
        ) for period in periods]
    else
        initial_point = hasproperty(sys, :default_initial_state) ? collect(Float64, getproperty(sys, :default_initial_state)) : zeros(Float64, sys.dim)
        [codim2_curve(sys, cfg, period; initial_point=copy(initial_point), params=copy(base_params)) for period in periods]
    end
    !isnothing(log) && log("Codim-2 tracing complete: $(length(curves)) curve(s) in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    diagnostics = Dict{String, Any}("curveCount" => length(curves))
    merge!(diagnostics, _jsonish_dict(get(map_data, "diagnostics", Dict{String, Any}())))
    return Dict(
        "bifurcation_map" => map_result,
        "codim2_curves" => curves,
        "diagnostics" => diagnostics
    ), nothing
end

function _run_power_spectrum_analysis(sys::ContinuousODE,
                                      base_params::Vector{Float64},
                                      run_config::Dict{String, Any};
                                      log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    param_values = sort(unique(_as_float_vector(get(run_config, "spectrumParamValues", Float64[]), Float64[])))
    isempty(param_values) && push!(param_values, base_params[param_index])
    window_value = Symbol(_as_string(get(run_config, "spectrumWindow", "hann"), "hann"))
    cfg = PowerSpectrumConfig(
        time_start=_as_float(get(run_config, "spectrumTimeStart", 0.0), 0.0),
        time_stop=_as_float(get(run_config, "spectrumTimeStop", 20.0), 20.0),
        dt=_as_float(get(run_config, "spectrumDt", 0.01), 0.01),
        tail_fraction=_as_float(get(run_config, "spectrumTailFraction", 0.6), 0.6),
        window=window_value,
        state_index=_as_int(get(run_config, "spectrumStateIndex", 1), 1),
        maxiters=_as_int(get(run_config, "spectrumMaxIters", 10_000_000), 10_000_000)
    )
    !isnothing(log) && log("Power spectrum started: parameter index=$(param_index), values=$(param_values), dt=$(cfg.dt), window=$(cfg.window)")
    started_ns = time_ns()
    solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
    reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
    abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
    results = PowerSpectrumResult[
        power_spectrum(
            sys,
            cfg;
            params=_inject_param(base_params, param_index, value, linked_param_indices),
            initial_point=copy(sys.default_initial_state),
            solver=solver,
            reltol=reltol,
            abstol=abstol
        )
        for value in param_values
    ]
    !isnothing(log) && log("Power spectrum complete: $(length(results)) spectrum run(s) in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict(
        "power_spectrum" => results,
        "spectrum_param_name" => sys.param_names[param_index],
        "spectrum_param_values" => param_values
    ), nothing
end

function _run_skeleton_analysis(sys::DynamicalSystem,
                                system_key::AbstractString,
                                system_options::AbstractDict{<:AbstractString, <:Any},
                                import_source::AbstractDict{<:AbstractString, <:Any},
                                base_params::Vector{Float64},
                                run_config::Dict{String, Any};
                                log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    periods = sort(unique(_as_int_vector(get(run_config, "periods", [1, 2]), [1, 2])))
    skeleton_param = _as_float(get(run_config, "skeletonParam", get(run_config, "skeletonParams", [base_params[param_index]]) isa AbstractVector ? first(get(run_config, "skeletonParams", [base_params[param_index]])) : base_params[param_index]), base_params[param_index])
    search_min, search_max = _explicit_search_bounds(run_config)
    if isnothing(search_min)
        search_min = _as_float_vector(get(run_config, "searchMin", fill(-3.0, state_dim(sys))), fill(-3.0, state_dim(sys)))
        search_max = _as_float_vector(get(run_config, "searchMax", fill(3.0, state_dim(sys))), fill(3.0, state_dim(sys)))
    end
    !isnothing(log) && log("Skeleton analysis started: periods=$(periods), skeleton parameter=$(skeleton_param)")
    started_ns = time_ns()
    solver_obj = sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params) : nothing
    cache_info = _workbench_skeleton_cache_payload(
        system_key,
        system_options,
        import_source,
        base_params,
        run_config,
        periods,
        skeleton_param;
        analysis_type="skeleton",
        search_min=search_min,
        search_max=search_max,
        n_initial=_as_int(get(run_config, "nInitial", 8), 8),
        tol=_as_float(get(run_config, "tol", sys isa ContinuousODE ? 1e-8 : 1e-10), sys isa ContinuousODE ? 1e-8 : 1e-10),
        max_iter=_as_int(get(run_config, "maxIter", sys isa ContinuousODE ? 40 : 50), sys isa ContinuousODE ? 40 : 50),
        fd_step=sys isa ContinuousODE ? _as_float(get(run_config, "fdStep", 1e-6), 1e-6) : nothing,
        solver_name=_workbench_solver_name(solver_obj),
        reltol=sys isa ContinuousODE ? _as_float(get(run_config, "reltol", 1e-8), 1e-8) : nothing,
        abstol=sys isa ContinuousODE ? _as_float(get(run_config, "abstol", 1e-8), 1e-8) : nothing,
        min_crossing_time=sys isa ContinuousODE ? _as_float(get(run_config, "minCrossingTime", 1e-6), 1e-6) : nothing,
        threaded=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1)
    )
    results = if sys isa ContinuousODE
        find_periodic_skeleton(
            sys,
            periods,
            skeleton_param;
            n_initial=_as_int(get(run_config, "nInitial", 8), 8),
            search_min=search_min,
            search_max=search_max,
            params=base_params,
            param_index=param_index,
            linked_param_indices=linked_param_indices,
            tol=_as_float(get(run_config, "tol", 1e-8), 1e-8),
            max_iter=_as_int(get(run_config, "maxIter", 40), 40),
            fd_step=_as_float(get(run_config, "fdStep", 1e-6), 1e-6),
            solver=solver_obj,
            reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
            abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
            threaded=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
            cache_file=get(cache_info, "file", nothing),
            cache_metadata=get(cache_info, "metadata", Dict{String, Any}()),
            cache_enabled=get(cache_info, "enabled", true)
        )
    else
        find_periodic_skeleton(
            sys,
            periods,
            skeleton_param;
            n_initial=_as_int(get(run_config, "nInitial", 8), 8),
            search_min=search_min,
            search_max=search_max,
            params=base_params,
            param_index=param_index,
            linked_param_indices=linked_param_indices,
            tol=_as_float(get(run_config, "tol", 1e-10), 1e-10),
            max_iter=_as_int(get(run_config, "maxIter", 50), 50),
            threaded=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
            cache_file=get(cache_info, "file", nothing),
            cache_metadata=get(cache_info, "metadata", Dict{String, Any}()),
            cache_enabled=get(cache_info, "enabled", true)
        )
    end

    !isnothing(log) && log("Skeleton analysis complete: $(length(results)) orbit candidate(s) in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")

    return Dict(
        "skeleton" => [Dict("period" => item.period, "point" => collect(Float64, item.point), "stable" => item.stable) for item in results],
        "skeleton_param" => skeleton_param
    ), nothing
end

function _run_basins_analysis(sys::DiscreteMap,
                              system_key::AbstractString,
                              system_options::AbstractDict{<:AbstractString, <:Any},
                              import_source::AbstractDict{<:AbstractString, <:Any},
                              base_params::Vector{Float64},
                              run_config::Dict{String, Any};
                              log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    x_index = clamp(_as_int(get(run_config, "basinsXIndex", 1), 1), 1, sys.dim)
    y_index = clamp(_as_int(get(run_config, "basinsYIndex", min(sys.dim, 2)), min(sys.dim, 2)), 1, sys.dim)
    ic_template = _as_float_vector(get(run_config, "basinsIcTemplate", Float64[]), Float64[])
    cfg = BasinsConfig(
        bif_param=_as_float(get(run_config, "basinsBifParam", base_params[param_index]), base_params[param_index]),
        max_period=_as_int(get(run_config, "basinsMaxPeriod", 8), 8),
        precision=_as_float(get(run_config, "basinsPrecision", 1e-4), 1e-4),
        iterations=_as_int(get(run_config, "bfIterations", 260), 260),
        x_min=_as_float(get(run_config, "gridXMin", -2.0), -2.0),
        x_max=_as_float(get(run_config, "gridXMax", 2.0), 2.0),
        x_steps=_as_int(get(run_config, "gridXSteps", 40), 40),
        y_min=_as_float(get(run_config, "gridYMin", -2.0), -2.0),
        y_max=_as_float(get(run_config, "gridYMax", 2.0), 2.0),
        y_steps=_as_int(get(run_config, "gridYSteps", 40), 40),
        fixed_params=copy(base_params),
        param_index=param_index,
        x_index=x_index,
        y_index=y_index,
        ic_template=ic_template
    )
    !isnothing(log) && log("Basins analysis started: grid=$(cfg.x_steps + 1)x$(cfg.y_steps + 1), max_period=$(cfg.max_period)")
    started_ns = time_ns()
    cache_spec = _basins_grid_cache_spec(sys, system_key, system_options, import_source, base_params, cfg; run_config=run_config)
    result, diagnostics = _grid_cached_basins(sys, cfg, cache_spec; log=log)
    !isnothing(log) && log("Basins analysis complete in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("basins" => result, "diagnostics" => Dict("gridCache" => diagnostics)), nothing
end

function _run_basins_analysis(sys::ContinuousODE,
                              system_key::AbstractString,
                              system_options::AbstractDict{<:AbstractString, <:Any},
                              import_source::AbstractDict{<:AbstractString, <:Any},
                              base_params::Vector{Float64},
                              run_config::Dict{String, Any};
                              log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    # IC grid varies two full-state dims (default 1, 2) over a template taken
    # from the system's default initial state, so the non-gridded dims keep
    # their physical resting value.
    x_index = clamp(_as_int(get(run_config, "basinsXIndex", 1), 1), 1, sys.dim)
    y_index = clamp(_as_int(get(run_config, "basinsYIndex", 2), 2), 1, sys.dim)
    ic_template = _as_float_vector(get(run_config, "basinsIcTemplate", sys.default_initial_state), sys.default_initial_state)
    cfg = BasinsConfig(
        bif_param=_as_float(get(run_config, "basinsBifParam", base_params[param_index]), base_params[param_index]),
        max_period=_as_int(get(run_config, "basinsMaxPeriod", 6), 6),
        precision=_as_float(get(run_config, "basinsPrecision", 1e-3), 1e-3),
        iterations=_as_int(get(run_config, "bfIterations", 120), 120),
        x_min=_as_float(get(run_config, "gridXMin", -2.0), -2.0),
        x_max=_as_float(get(run_config, "gridXMax", 2.0), 2.0),
        x_steps=_as_int(get(run_config, "gridXSteps", 40), 40),
        y_min=_as_float(get(run_config, "gridYMin", -2.0), -2.0),
        y_max=_as_float(get(run_config, "gridYMax", 2.0), 2.0),
        y_steps=_as_int(get(run_config, "gridYSteps", 40), 40),
        fixed_params=copy(base_params),
        param_index=param_index,
        min_crossing_time=_workbench_min_crossing_time(run_config),
        x_index=x_index,
        y_index=y_index,
        ic_template=copy(ic_template)
    )
    solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
    !isnothing(log) && log("Basins analysis started: grid=$(cfg.x_steps + 1)x$(cfg.y_steps + 1), max_period=$(cfg.max_period)")
    started_ns = time_ns()
    reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
    abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
    cache_spec = _basins_grid_cache_spec(sys, system_key, system_options, import_source, base_params, cfg; run_config=run_config, solver=solver, reltol=reltol, abstol=abstol)
    result, diagnostics = _grid_cached_basins(sys, cfg, cache_spec; solver=solver, reltol=reltol, abstol=abstol, log=log)
    !isnothing(log) && log("Basins analysis complete in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("basins" => result, "diagnostics" => Dict("gridCache" => diagnostics)), nothing
end

function _run_bifurcation_map_analysis(sys::DynamicalSystem,
                                       system_key::AbstractString,
                                       system_options::AbstractDict{<:AbstractString, <:Any},
                                       import_source::AbstractDict{<:AbstractString, <:Any},
                                       base_params::Vector{Float64},
                                       run_config::Dict{String, Any};
                                       log::Union{Nothing, Function}=nothing)
    length(sys.param_names) >= 2 || error("2D bifurcation maps require a system with at least two parameters.")
    a_param = Symbol(_as_string(get(run_config, "mapAParam", String(first(sys.param_names))), String(first(sys.param_names))))
    b_param = Symbol(_as_string(get(run_config, "mapBParam", length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))), length(sys.param_names) >= 2 ? String(sys.param_names[2]) : String(first(sys.param_names))))
    a_index = something(findfirst(==(a_param), sys.param_names), 1)
    b_index = something(findfirst(==(b_param), sys.param_names), min(length(sys.param_names), 2))
    a_index != b_index || error("Choose two distinct parameter axes for the 2D bifurcation map.")
    a_linked = _resolve_map_linked_param_indices(sys, run_config, "mapALinkedParams", a_index, b_index)
    b_linked = _resolve_map_linked_param_indices(sys, run_config, "mapBLinkedParams", b_index, a_index)
    isempty(intersect(a_linked, b_linked)) || error("A linked map parameter cannot also be linked to the B axis.")
    map_bailout_enabled = _as_bool(get(run_config, "mapDivergenceBailout", false), false)
    raw_map_cutoff = get(run_config, "mapAmplitudeCutoff", nothing)
    parsed_map_cutoff = try
        isnothing(raw_map_cutoff) ? 500.0 : _as_float(raw_map_cutoff, 500.0)
    catch
        500.0
    end
    map_cutoff_value = isfinite(parsed_map_cutoff) && parsed_map_cutoff > 0.0 ? parsed_map_cutoff : 500.0
    map_divergence_cutoff = map_bailout_enabled ? map_cutoff_value : Inf
    seed_settings = _map_seed_settings_from_run_config(run_config)
    raw_map_initial_point = get(run_config, "mapInitialPoint", nothing)
    map_initial_point = if isnothing(raw_map_initial_point)
        sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing
    else
        parsed = _as_float_vector(raw_map_initial_point, Float64[])
        isempty(parsed) ? (sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing) : parsed
    end
    multistability_initial_points = _as_float_vector_list(
        get(run_config, "mapMultiSeedInitialPoints", nothing),
        "mapMultiSeedInitialPoints"
    )
    if !isempty(multistability_initial_points) && seed_settings.map_seed_mode != "fixed"
        error("mapMultiSeedInitialPoints requires mapSeedMode=fixed; neighbour-seeded 2D maps are traversal-dependent.")
    end
    neighbor_tile_size_a = haskey(run_config, "mapNeighborTileSizeA") ? something(_optional_nonnegative_int(get(run_config, "mapNeighborTileSizeA", nothing), "mapNeighborTileSizeA"), 0) : 0
    neighbor_tile_size_b = haskey(run_config, "mapNeighborTileSizeB") ? something(_optional_nonnegative_int(get(run_config, "mapNeighborTileSizeB", nothing), "mapNeighborTileSizeB"), 0) : 0
    cfg = BifurcationMapConfig(
        a_min=_as_float(get(run_config, "mapAMin", 0.0), 0.0),
        a_max=_as_float(get(run_config, "mapAMax", 1.0), 1.0),
        a_steps=_as_int(get(run_config, "mapASteps", 30), 30),
        b_min=_as_float(get(run_config, "mapBMin", 0.0), 0.0),
        b_max=_as_float(get(run_config, "mapBMax", 1.0), 1.0),
        b_steps=_as_int(get(run_config, "mapBSteps", 30), 30),
        a_index=a_index,
        b_index=b_index,
        a_linked_param_indices=a_linked,
        b_linked_param_indices=b_linked,
        max_period=_as_int(get(run_config, "mapMaxPeriod", 8), 8),
        precision=_as_float(get(run_config, "mapPrecision", 1e-4), 1e-4),
        iterations=_as_int(get(run_config, "mapIterations", 240), 240),
        base_params=copy(base_params),
        divergence_cutoff=map_divergence_cutoff,
        reuse_neighbor_seeds=seed_settings.reuse_neighbor_seeds,
        neighbor_transient=seed_settings.neighbor_transient,
        neighbor_tile_size_a=neighbor_tile_size_a,
        neighbor_tile_size_b=neighbor_tile_size_b,
        multistability_initial_points=multistability_initial_points,
        lyapunov_enabled=_as_bool(get(run_config, "mapLyapunovEnabled", false), false),
        lyapunov_iterations=_as_int(get(run_config, "mapLyapunovIterations", 0), 0),
        lyapunov_transient=haskey(run_config, "mapLyapunovTransient") ? _optional_nonnegative_int(get(run_config, "mapLyapunovTransient", nothing), "mapLyapunovTransient") : nothing,
        lyapunov_perturbation=_as_float(get(run_config, "mapLyapunovPerturbation", 1e-8), 1e-8),
        lyapunov_neutral_tolerance=_as_float(get(run_config, "mapLyapunovNeutralTolerance", 1e-3), 1e-3),
        min_crossing_time=_workbench_min_crossing_time(run_config),
        adaptive_refinement_enabled=_as_bool(get(run_config, "mapAdaptiveRefinement", false), false),
        adaptive_refinement_max_depth=_as_int(get(run_config, "mapAdaptiveMaxDepth", 1), 1),
        adaptive_refinement_budget=_as_int(get(run_config, "mapAdaptiveBudget", 0), 0),
        adaptive_refinement_min_confidence=_as_float(get(run_config, "mapAdaptiveMinConfidence", 0.0), 0.0),
        adaptive_refinement_confidence_delta=_as_float(get(run_config, "mapAdaptiveConfidenceDelta", 0.0), 0.0)
    )
    start_neighbor_diag = _map_neighbor_seed_diagnostics(cfg; na=cfg.a_steps + 1, nb=cfg.b_steps + 1)
    started_ns = time_ns()
    result, diagnostics = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
        abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
        cache_spec = _bifurcation_map_grid_cache_spec(sys, system_key, system_options, import_source, base_params, cfg; run_config=run_config, initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point), solver=solver, reltol=reltol, abstol=abstol)
        if !isnothing(log)
            grid_cache_state = cache_spec["enabled"] ? "enabled" : "disabled"
            disabled_reason = get(cache_spec, "disabledReason", nothing)
            divergence_cutoff = isfinite(cfg.divergence_cutoff) ? string(cfg.divergence_cutoff) : "disabled"
            tile_size = (get(start_neighbor_diag, "tileSizeA", nothing), get(start_neighbor_diag, "tileSizeB", nothing))
            log("2D bifurcation map started: axes=($(_axis_sweep_label(sys, a_index, a_linked)), $(_axis_sweep_label(sys, b_index, b_linked))), grid=$(cfg.a_steps + 1)x$(cfg.b_steps + 1), max_period=$(cfg.max_period), seed_mode=$(_map_seed_mode(cfg)), multistability_seeds=$(1 + length(cfg.multistability_initial_points)), lyapunov=$(_map_lyapunov_enabled(cfg)), lyapunov_iterations=$(_map_lyapunov_iterations(cfg)), adaptive_refinement=$(cfg.adaptive_refinement_enabled), adaptive_depth=$(cfg.adaptive_refinement_max_depth), adaptive_budget=$(cfg.adaptive_refinement_budget), full_transient=$(_map_transient_budget(cfg)), neighbor_transient=$(repr(_map_effective_neighbor_transient(cfg))), tile_size=$(repr(tile_size)), tile_count=$(get(start_neighbor_diag, "tileCount", 0)), divergence_cutoff=$(divergence_cutoff), grid_cache=$(grid_cache_state), grid_cache_disabled_reason=$(disabled_reason)")
        end
        _grid_cached_bifurcation_map(sys, cfg, cache_spec;
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            log=log
        )
    else
        cache_spec = _bifurcation_map_grid_cache_spec(sys, system_key, system_options, import_source, base_params, cfg; run_config=run_config, initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point))
        if !isnothing(log)
            grid_cache_state = cache_spec["enabled"] ? "enabled" : "disabled"
            disabled_reason = get(cache_spec, "disabledReason", nothing)
            divergence_cutoff = isfinite(cfg.divergence_cutoff) ? string(cfg.divergence_cutoff) : "disabled"
            tile_size = (get(start_neighbor_diag, "tileSizeA", nothing), get(start_neighbor_diag, "tileSizeB", nothing))
            log("2D bifurcation map started: axes=($(_axis_sweep_label(sys, a_index, a_linked)), $(_axis_sweep_label(sys, b_index, b_linked))), grid=$(cfg.a_steps + 1)x$(cfg.b_steps + 1), max_period=$(cfg.max_period), seed_mode=$(_map_seed_mode(cfg)), multistability_seeds=$(1 + length(cfg.multistability_initial_points)), lyapunov=$(_map_lyapunov_enabled(cfg)), lyapunov_iterations=$(_map_lyapunov_iterations(cfg)), adaptive_refinement=$(cfg.adaptive_refinement_enabled), adaptive_depth=$(cfg.adaptive_refinement_max_depth), adaptive_budget=$(cfg.adaptive_refinement_budget), full_transient=$(_map_transient_budget(cfg)), neighbor_transient=$(repr(_map_effective_neighbor_transient(cfg))), tile_size=$(repr(tile_size)), tile_count=$(get(start_neighbor_diag, "tileCount", 0)), divergence_cutoff=$(divergence_cutoff), grid_cache=$(grid_cache_state), grid_cache_disabled_reason=$(disabled_reason)")
        end
        _grid_cached_bifurcation_map(sys, cfg, cache_spec; initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point), log=log)
    end
    neighbor_seed = get(diagnostics, "neighborSeed", _map_neighbor_seed_diagnostics(cfg; na=cfg.a_steps + 1, nb=cfg.b_steps + 1))
    if !isnothing(log)
        seed_mode = get(neighbor_seed, "seedMode", "fixed")
        resets = get(neighbor_seed, "resets", 0)
        invalid_resets = get(neighbor_seed, "invalidResets", 0)
        period_change_recomputes = get(neighbor_seed, "periodChangeRecomputes", 0)
        tile_count = get(neighbor_seed, "tileCount", 0)
        log("2D neighbor-seed diagnostics: seed_mode=$(seed_mode), resets=$(resets), invalidResets=$(invalid_resets), periodChangeRecomputes=$(period_change_recomputes), tileCount=$(tile_count)")
    end
    !isnothing(log) && log("2D bifurcation map complete in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    payload_diagnostics = Dict{String, Any}("gridCache" => diagnostics, "neighborSeed" => neighbor_seed)
    haskey(diagnostics, "multistability") && (payload_diagnostics["multistability"] = diagnostics["multistability"])
    haskey(diagnostics, "lyapunov") && (payload_diagnostics["lyapunov"] = diagnostics["lyapunov"])
    haskey(diagnostics, "adaptiveRefinement") && (payload_diagnostics["adaptiveRefinement"] = diagnostics["adaptiveRefinement"])
    return Dict("bifurcation_map" => result, "diagnostics" => payload_diagnostics), nothing
end

function _run_basins_analysis(sys::DiscreteMap, base_params::Vector{Float64}, run_config::Dict{String, Any};
                              log::Union{Nothing, Function}=nothing)
    return _run_basins_analysis(sys, "ad_hoc:$(replace(sys.name, ' ' => '_'))", Dict{String, Any}(), Dict{String, Any}(), base_params, run_config; log=log)
end

function _run_basins_analysis(sys::ContinuousODE, base_params::Vector{Float64}, run_config::Dict{String, Any};
                              log::Union{Nothing, Function}=nothing)
    return _run_basins_analysis(sys, "ad_hoc:$(replace(sys.name, ' ' => '_'))", Dict{String, Any}(), Dict{String, Any}(), base_params, run_config; log=log)
end

function _run_bifurcation_map_analysis(sys::DynamicalSystem, base_params::Vector{Float64}, run_config::Dict{String, Any};
                                       log::Union{Nothing, Function}=nothing)
    return _run_bifurcation_map_analysis(sys, "ad_hoc:$(replace(sys.name, ' ' => '_'))", Dict{String, Any}(), Dict{String, Any}(), base_params, run_config; log=log)
end

function _run_phase_portrait_analysis(sys::ContinuousODE, base_params::Vector{Float64}, run_config::Dict{String, Any};
                                      log::Union{Nothing, Function}=nothing)
    cfg = PhasePortraitConfig(
        time_start=_as_float(get(run_config, "phaseTimeStart", 0.0), 0.0),
        time_stop=_as_float(get(run_config, "phaseTimeStop", sys.tspan_hint), sys.tspan_hint),
        tail_fraction=_as_float(get(run_config, "phaseTailFraction", 0.35), 0.35),
        poincare_crossings=_as_int(get(run_config, "phasePoincareCrossings", 50), 50),
        min_crossing_time=_as_float(get(run_config, "minCrossingTime", 1e-6), 1e-6),
        max_saved_points=_as_int(get(run_config, "phaseMaxSavedPoints", 5000), 5000),
        maxiters=_as_int(get(run_config, "phaseMaxIters", 10_000_000), 10_000_000)
    )
    !isnothing(log) && log("Phase portrait started: tspan=($(cfg.time_start), $(cfg.time_stop)), tail_fraction=$(cfg.tail_fraction), poincare_crossings=$(cfg.poincare_crossings), max_saved_points=$(cfg.max_saved_points)")
    started_ns = time_ns()
    result = phase_portrait(sys, cfg;
        params=copy(base_params),
        initial_point=copy(sys.default_initial_state),
        solver=_workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params),
        reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
        abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
        state_names=_phase_state_symbols(sys)
    )
    !isnothing(log) && log("Phase portrait complete in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms; trajectory points=$(length(result.t)), section points=$(size(result.poincare_points, 1))")
    return Dict("phase_portrait" => result), nothing
end

function _run_workbench_analysis(payload::Dict{String, Any})
    started_ns = time_ns()
    analysis_type = _as_string(get(payload, "analysisType", "atlas"), "atlas")

    system_key = _as_string(get(payload, "systemKey", "vilnius"), "vilnius")
    session_id = string(uuid4())
    log_file = _workbench_log_path(session_id, analysis_type, system_key)
    log = _workbench_logger(log_file)
    _begin_workbench_active_log(log_file) || throw(WorkbenchBusyError("Another analysis is already running. Wait for it to finish before starting a new run."))
    log("[PHASE] Starting $(analysis_type)")
    log("Starting workbench analysis type='$(analysis_type)' for system='$(system_key)' with Threads.nthreads()=$(Threads.nthreads())")
    system_options = _plain(get(payload, "systemOptions", Dict{String, Any}()))
    run_config = _plain(get(payload, "runConfig", Dict{String, Any}()))
    try
        spec = _workbench_system_spec(system_key)
        _supports_analysis(spec, analysis_type) || error("Analysis '$analysis_type' is not supported for system '$(spec["label"])'.")
        run_config = _sanitize_workbench_run_config(spec, run_config)
        sys, resolved_options = _instantiate_workbench_system(system_key, system_options)

        default_params = get(spec["analysisDefaults"], "analysisParams", Dict{String, Any}())
        merged_run_config = _merge_workbench_run_config(spec["analysisDefaults"], run_config)
        base_params = _resolve_base_params(sys, get(merged_run_config, "analysisParams", Dict{String, Any}()), default_params)
        _apply_workbench_runtime_overrides!(sys, base_params, analysis_type, merged_run_config; log=log)
        log("Resolved run configuration: threaded=$(_as_bool(get(merged_run_config, "threaded", false), false)), paramMin=$(get(merged_run_config, "paramMin", "n/a")), paramMax=$(get(merged_run_config, "paramMax", "n/a"))")

        import_source = _jsonish_dict(get(spec, "importSource", Dict{String, Any}()))
        cache_key = _workbench_result_key(analysis_type, system_key, resolved_options, import_source, base_params, merged_run_config)
        cache_result_file = _workbench_result_path(cache_key, analysis_type, system_key)
        cache_enabled = _as_bool(get(merged_run_config, "fileCache", true), true)

        if cache_enabled && isfile(cache_result_file)
            try
                cached_session = _load_workbench_result(cache_result_file; log_file=log_file)
                cached_session.cache_hit = true
                cached_session.log_file = log_file
                log("Result cache hit: loaded stored analysis from '$(cache_result_file)'.")
                return cached_session
            catch err
                bt = catch_backtrace()
                log("WARNING: Failed to load cached result '$(cache_result_file)'; recomputing. $(sprint(io -> showerror(io, err, bt)))")
            end
        else
            log(cache_enabled ? "Result cache miss: computing analysis and storing it at '$(cache_result_file)'." : "Result cache disabled for this run; computing analysis without writing a cache artifact.")
        end

        log("[PHASE] Computing $(analysis_type)")
        data, initial_snapshot = if analysis_type == "continuation"
            _run_continuation_analysis(sys, system_key, resolved_options, spec, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "atlas"
            _run_atlas_analysis(sys, system_key, resolved_options, spec, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "brute_force"
            _run_bruteforce_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "lyapunov_diagram"
            _run_lyapunov_analysis(sys, base_params, merged_run_config; log=log)
        elseif analysis_type == "lyapunov_field"
            _run_lyapunov_field_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "codim2_curves"
            _run_codim2_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "phase_portrait"
            sys isa ContinuousODE || error("Phase portraits are currently available only for continuous ODE systems.")
            _run_phase_portrait_analysis(sys, base_params, merged_run_config; log=log)
        elseif analysis_type == "power_spectrum"
            sys isa ContinuousODE || error("Power spectra are currently available only for continuous ODE systems.")
            _run_power_spectrum_analysis(sys, base_params, merged_run_config; log=log)
        elseif analysis_type == "skeleton"
            _run_skeleton_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "basins"
            _run_basins_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "bifurcation_map"
            _run_bifurcation_map_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        else
            error("Unsupported analysis type '$analysis_type'.")
        end

        _check_workbench_abort()
        log("[PHASE] Finalising")
        runtime_ms = (time_ns() - started_ns) / 1.0e6
        log("Analysis complete in $(round(runtime_ms, digits=2)) ms")

        session = WorkbenchSession(
            session_id,
            analysis_type,
            system_key,
            String(spec["label"]),
            sys,
            resolved_options,
            import_source,
            base_params,
            Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(merged_run_config)),
            data,
            WorkbenchSnapshot[],
            initial_snapshot,
            nothing,
            nothing,
            runtime_ms,
            0.0,
            log_file,
            cache_enabled ? cache_result_file : nothing,
            cache_key,
            false,
            Dict{String, Any}()
        )
        if cache_enabled
            try
                _write_workbench_result(session, cache_result_file)
                log("Stored analysis result at '$(cache_result_file)'.")
            catch err
                bt = catch_backtrace()
                log("WARNING: Failed to store analysis result at '$(cache_result_file)'. $(sprint(io -> showerror(io, err, bt)))")
            end
        end
        return session
    catch err
        if err isa WorkbenchAbortedError
            log("[PHASE] Aborted")
            log("Analysis aborted by user after $(round((time_ns() - started_ns) / 1.0e6, digits=2)) ms")
            rethrow()
        end
        bt = catch_backtrace()
        log("ERROR: $(sprint(io -> showerror(io, err, bt)))")
        throw(ErrorException("$(sprint(showerror, err)) See log: $(log_file)"))
    finally
        _clear_workbench_active_log(log_file)
        _reset_workbench_abort()
    end
end

"""
Unwrap a `TaskFailedException` to expose the underlying exception (and its
backtrace) raised inside the failed `Threads.@spawn` task. When the input is not
a `TaskFailedException`, return it together with the supplied fallback backtrace.

This keeps log lines and UI summaries free of the "TaskFailedException nested task
error:" wrapper noise — the root cause is what matters for diagnosing PALC
non-convergence or similar continuation failures.
"""
function _unwrap_task_failure(err, fallback_bt)
    err isa TaskFailedException || return (err, fallback_bt)
    try
        exceptions = current_exceptions(err.task)
        if !isempty(exceptions)
            inner = exceptions[end]
            return (inner.exception, inner.backtrace)
        end
    catch
    end
    return (err, fallback_bt)
end

"""
Wrap a per-branch refinement-result computation so that a single branch's failure
(typically a non-convergent PALC seed at one parameter) does not abort the entire
preview. The failure is logged via `log` (so it lands in the per-session log file
that the development guide calls out as the authoritative progress trail) and recorded as a
failure summary so the UI can surface which periods went wrong. The caller's
`entry` is preserved unchanged in the returned tuple, so the resulting preview
snapshot reflects the working refinements alongside the original branches for the
ones that could not be refined.

When `work` is a `fetch(task)` from the threaded path, the rethrown exception is
a `TaskFailedException`. We unwrap it so the log and the summary carry the inner
exception's message and stack trace rather than the wrapper.
"""
function _safe_branch_preview_result(entry::WorkbenchBranchEntry, work::Function;
                                     log::Union{Nothing, Function}=nothing)
    try
        return work()
    catch err
        inner_err, inner_bt = _unwrap_task_failure(err, catch_backtrace())
        message = sprint(io -> showerror(io, inner_err, inner_bt))
        !isnothing(log) && log("Preview refinement FAILED for P$(entry.branch.period) branch $(entry.id): $(message)")
        failure_summary = Dict{String, Any}(
            "status" => "failed",
            "branchId" => entry.id,
            "period" => entry.branch.period,
            "error" => sprint(showerror, inner_err)
        )
        return (matched=true, updated=false, period=entry.branch.period, entry=entry, summary=failure_summary)
    end
end

function _create_preview_snapshot(session::WorkbenchSession, payload::Dict{String, Any}; log::Union{Nothing, Function}=nothing)
    session.analysis_type == "atlas" || error("Manual refinement previews are available only for atlas sessions.")
    !isnothing(session.current_snapshot) || error("No continuation snapshot is available to refine.")

    raw_selection = _plain(get(payload, "selection", Dict{String, Any}()))
    selection = _normalize_selection(raw_selection)
    session_periods = _as_int_vector(get(session.run_config, "periods", Int[]), Int[])
    selected_periods = Set(_as_int_vector(get(payload, "periods", session_periods), session_periods))
    auto_factor = _as_bool(get(payload, "autoFactor", true), true)
    default_discover = !_session_has_prior_discovery(session)
    discover_missing_periods = _as_bool(get(payload, "discoverMissingPeriods", default_discover), default_discover)
    extend_existing_only = _as_bool(get(payload, "extendExistingOnly", false), false)
    user_factor = get(payload, "factor", nothing)
    factor_override = isnothing(user_factor) ? nothing : _as_float(user_factor)
    newton_tol = haskey(payload, "newtonTol") ? _as_float(payload["newtonTol"]) : nothing
    newton_max_iter = haskey(payload, "newtonMaxIter") ? _as_int(payload["newtonMaxIter"]) : nothing
    cont_config = session.data["cont_config"]
    search_min = session.data["search_min"]
    search_max = session.data["search_max"]
    threaded = _as_bool(get(session.run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1)

    next_entries = WorkbenchBranchEntry[]
    refinement_summary = Dict{String, Any}[]
    matched = 0
    refined_existing = 0
    matched_periods = Set{Int}()
    selected_period_list = sort!(collect(selected_periods))
    param_label = _as_string(get(session.run_config, "bifurcationParam", isempty(session.system.param_names) ? "param" : String(first(session.system.param_names))), isempty(session.system.param_names) ? "param" : String(first(session.system.param_names)))
    !isnothing(log) && log("Preview refinement requested over $(param_label) ∈ [$(round(selection.xMin, digits=6)), $(round(selection.xMax, digits=6))] for periods $(isempty(selected_period_list) ? "[]" : selected_period_list); autoFactor=$(auto_factor), discoverMissingPeriods=$(discover_missing_periods), extendExistingOnly=$(extend_existing_only), threaded=$(threaded)")

    branch_entries = session.current_snapshot.branches
    matched_indices = Int[]
    branch_results = Vector{Union{Nothing, NamedTuple}}(undef, length(branch_entries))
    fill!(branch_results, nothing)
    for (idx, entry) in enumerate(branch_entries)
        branch = entry.branch
        if (branch.period in selected_periods) && _entry_intersects_selection(session, entry, selection)
            push!(matched_indices, idx)
        else
            branch_results[idx] = (matched=false, updated=false, period=branch.period, entry=entry, summary=nothing)
        end
    end

    matched = length(matched_indices)
    threaded_branch_refinement = threaded && Threads.nthreads() > 1 && matched > 1
    threaded_interval_refinement = threaded && Threads.nthreads() > 1 && matched == 1
    !isnothing(log) && matched > 0 && log("Preview refinement execution plan: matchedBranches=$(matched), threadedBranches=$(threaded_branch_refinement), threadedIntervals=$(threaded_interval_refinement)")

    if threaded_branch_refinement
        tasks = Dict{Int, Task}()
        for idx in matched_indices
            entry = branch_entries[idx]
            factor = isnothing(factor_override) || auto_factor ? _suggest_refine_factor(entry.branch, selection, cont_config) : factor_override
            tasks[idx] = Threads.@spawn _preview_refinement_result(
                session,
                entry,
                selection,
                cont_config,
                search_min,
                search_max;
                factor=factor,
                newton_tol=newton_tol,
                newton_max_iter=newton_max_iter,
                extend_existing_only=extend_existing_only,
                threaded_intervals=false,
                log=log
            )
        end
        for idx in matched_indices
            entry = branch_entries[idx]
            branch_results[idx] = _safe_branch_preview_result(entry, () -> fetch(tasks[idx]); log=log)
        end
    else
        for idx in matched_indices
            entry = branch_entries[idx]
            factor = isnothing(factor_override) || auto_factor ? _suggest_refine_factor(entry.branch, selection, cont_config) : factor_override
            branch_results[idx] = _safe_branch_preview_result(entry, () -> _preview_refinement_result(
                session,
                entry,
                selection,
                cont_config,
                search_min,
                search_max;
                factor=factor,
                newton_tol=newton_tol,
                newton_max_iter=newton_max_iter,
                extend_existing_only=extend_existing_only,
                threaded_intervals=threaded_interval_refinement,
                log=log
            ); log=log)
        end
    end

    refinement_failed = 0
    for idx in eachindex(branch_results)
        result = branch_results[idx]
        isnothing(result) && continue
        if result.matched
            push!(matched_periods, result.period)
            if result.updated
                refined_existing += 1
                push!(refinement_summary, result.summary)
            elseif !isnothing(result.summary) && get(result.summary, "status", "") == "failed"
                # Per-branch refinement raised; we already logged the stack trace
                # at the point of failure. Preserve the original entry so the
                # snapshot reflects "no change" for this branch and carry the
                # failure summary forward so the UI can surface it.
                refinement_failed += 1
                push!(refinement_summary, result.summary)
            else
                !isnothing(log) && log("Preview extension skipped for branch $(branch_entries[idx].id): P$(result.period) already covers the selected parameter interval.")
            end
        end
        push!(next_entries, result.entry)
    end

    discovery_periods = discover_missing_periods ? [period for period in selected_period_list if !(period in matched_periods)] : Int[]
    discovered_count = 0
    if !isempty(discovery_periods)
        discovery_factor = isnothing(factor_override) ? 4.0 : factor_override
        discovered_branches, discovery_summary, discovery_config, discovery_search_min, discovery_search_max = _discover_selection_branches(
            session,
            selection,
            discovery_periods,
            cont_config;
            factor=discovery_factor,
            newton_tol=newton_tol,
            newton_max_iter=newton_max_iter,
            log=log
        )
        append!(refinement_summary, discovery_summary)
        discovered_count = length(discovered_branches)
        for branch in discovered_branches
            metadata = _branch_metadata_with_defaults(
                branch;
                source="preview-added",
                generation=0,
                config=discovery_config,
                metadata=Dict(
                    "selection" => Dict("xMin" => selection.xMin, "xMax" => selection.xMax, "yMin" => selection.yMin, "yMax" => selection.yMax),
                    "discoveryFactor" => discovery_factor,
                    "searchMin" => copy(discovery_search_min),
                    "searchMax" => copy(discovery_search_max),
                    "discovery" => true
                ),
                system=session.system,
                base_params=session.base_params,
                linked_param_indices=discovery_config.linked_param_indices,
                solver=session.system isa ContinuousODE ? _session_solver(session) : nothing,
                reltol=_session_reltol(session),
                abstol=_session_abstol(session),
                diagnostic_max_points=_branch_diagnostic_max_points(session.system, session.run_config)
            )
            push!(next_entries, _branch_entry(branch; source="preview-added", notes=["Added from selection discovery over [$(round(selection.xMin, digits=4)), $(round(selection.xMax, digits=4))]"], metadata=metadata))
        end
    end

    if refined_existing == 0 && discovered_count == 0
        if refinement_failed > 0 && refinement_failed == matched
            error("All $(refinement_failed) matched branch refinement(s) failed; see the session log for stack traces.")
        elseif refinement_failed > 0
            skipped = matched - refinement_failed
            error("$(refinement_failed) matched branch refinement(s) failed and $(skipped) were skipped because they already cover the selected interval; see the session log for stack traces.")
        elseif matched > 0 && extend_existing_only
            error(discover_missing_periods ? "Intersecting branches already cover the selected interval, and no additional missing-period branches were recovered there." : "Intersecting branches already cover the selected interval; disable extend-only to regenerate them at smaller step sizes.")
        elseif discover_missing_periods
            error("No continuation branches intersected the selected region for the chosen periods, and no new branches were recovered from that region.")
        else
            error("No continuation branches intersected the selected region for the chosen periods.")
        end
    end
    !isnothing(log) && log("Preview refinement completed: intersected $(matched) branch(es), updated $(refined_existing) branch(es), failed $(refinement_failed) branch(es), and added $(discovered_count) branch(es) over $(param_label) ∈ [$(round(selection.xMin, digits=6)), $(round(selection.xMax, digits=6))].")

    WorkbenchSnapshot(
        string(uuid4()),
        "Preview $(length(session.history) + 1)",
        next_entries,
        now(),
        refinement_summary
    )
end

function _register_imported_source(source::Dict{String, Any})
    constructor = _resolve_imported_constructor(source["filePath"], source["constructorName"])
    kwargs = _jsonish_dict(source["constructorKwargs"])
    sys = _invoke_constructor(constructor, kwargs)
    sys isa DynamicalSystem || error("Imported constructor '$(_as_string(source["constructorName"], ""))' did not return a DynamicalSystem.")
    return _imported_system_spec(source, sys, kwargs)
end

function _commit_imported_specs!(specs::AbstractVector{<:AbstractDict{<:AbstractString, <:Any}})
    lock(_WORKBENCH_LOCK) do
        for spec in specs
            spec_id = _as_string(get(spec, "id", ""), "")
            isempty(spec_id) && error("Imported system spec is missing an id.")
            _WORKBENCH_IMPORTED_SPECS[spec_id] = spec
        end
    end
    return specs
end

function _import_error_entry(path::AbstractString, message::AbstractString; id::Union{Nothing, AbstractString}=nothing)
    payload = Dict{String, Any}(
        "path" => normpath(String(path)),
        "message" => String(message)
    )
    !isnothing(id) && !isempty(String(id)) && (payload["id"] = String(id))
    return payload
end

function _format_catalog_import_errors(root::AbstractString, errors::AbstractVector{<:AbstractDict{<:AbstractString, <:Any}})
    lines = ["No valid custom models could be imported from $(root)."]
    for entry in errors
        path = _as_string(get(entry, "path", ""), "")
        message = _as_string(get(entry, "message", "Unknown import error."), "Unknown import error.")
        id = _as_string(get(entry, "id", ""), "")
        id_note = isempty(id) ? "" : " [$(id)]"
        push!(lines, "- $(path)$(id_note): $(message)")
    end
    return join(lines, "\n")
end

function _register_imported_systems(payload::Dict{String, Any})
    file_path = _as_string(get(payload, "filePath", ""), "")
    isempty(file_path) && error("Provide a Julia source file path, a custom model manifest path, or a custom model catalog directory.")
    resolved_path = normpath(abspath(file_path))
    if isdir(resolved_path)
        manifest_paths = _workbench_model_manifest_paths(resolved_path)
        isempty(manifest_paths) && error("No custom model manifests were found under $(resolved_path). Add one or more 'model.json' files.")
        sources = Dict{String, Any}[]
        errors = Dict{String, Any}[]
        for path in manifest_paths
            try
                push!(sources, _manifest_import_source(path, _load_workbench_model_manifest(path)))
            catch err
                push!(errors, _import_error_entry(path, sprint(showerror, err)))
            end
        end

        duplicate_paths = Dict{String, Vector{String}}()
        for source in sources
            spec_id = _as_string(get(source, "id", ""), "")
            push!(get!(duplicate_paths, spec_id, String[]), _as_string(get(source, "manifestPath", ""), ""))
        end
        duplicate_ids = Set(filter(id -> length(get(duplicate_paths, id, String[])) > 1, keys(duplicate_paths)))
        for source in sources
            spec_id = _as_string(get(source, "id", ""), "")
            spec_id in duplicate_ids || continue
            push!(errors, _import_error_entry(
                _as_string(get(source, "manifestPath", ""), resolved_path),
                "Duplicate imported id '$(spec_id)' in catalog. Give each manifest a unique 'id'.";
                id=spec_id
            ))
        end
        valid_sources = [source for source in sources if !(_as_string(get(source, "id", ""), "") in duplicate_ids)]

        specs = Dict{String, Any}[]
        for source in valid_sources
            try
                push!(specs, _register_imported_source(source))
            catch err
                push!(errors, _import_error_entry(
                    _as_string(get(source, "manifestPath", ""), resolved_path),
                    sprint(showerror, err);
                    id=_as_string(get(source, "id", ""), "")
                ))
            end
        end

        isempty(specs) && error(_format_catalog_import_errors(resolved_path, errors))
        committed = _commit_imported_specs!(specs)
        return Dict(
            "systems" => committed,
            "errors" => errors,
            "importedCount" => length(committed),
            "skippedCount" => length(errors)
        )
    elseif endswith(lowercase(resolved_path), ".json")
        _is_workbench_model_manifest_name(resolved_path) || error("Custom model manifests must be named 'model.json' or '*.model.json' (got $(basename(resolved_path))).")
        source = _manifest_import_source(resolved_path, _load_workbench_model_manifest(resolved_path))
        committed = _commit_imported_specs!([_register_imported_source(source)])
        return Dict(
            "systems" => committed,
            "errors" => Dict{String, Any}[],
            "importedCount" => 1,
            "skippedCount" => 0
        )
    end

    constructor_name = _as_string(get(payload, "constructorName", ""), "")
    isempty(constructor_name) && error("Provide the constructor function name to call from the imported Julia file.")

    source = Dict{String, Any}(
        "id" => "imported:$(uuid4())",
        "filePath" => resolved_path,
        "constructorName" => constructor_name,
        "label" => _as_string(get(payload, "label", constructor_name), constructor_name),
        "description" => _as_string(get(payload, "description", "Imported user-defined system."), "Imported user-defined system."),
        "constructorKwargs" => _jsonish_dict(get(payload, "constructorKwargs", Dict{String, Any}())),
        "parameterDocs" => _jsonish_dict(get(payload, "parameterDocs", Dict{String, Any}()))
    )
    committed = _commit_imported_specs!([_register_imported_source(source)])
    return Dict(
        "systems" => committed,
        "errors" => Dict{String, Any}[],
        "importedCount" => 1,
        "skippedCount" => 0
    )
end

_register_imported_system(payload::Dict{String, Any}) = only(_register_imported_systems(payload)["systems"])

function _ensure_imported_spec(source::AbstractDict{<:AbstractString, <:Any})
    source_dict = Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(source))
    spec_id = _as_string(get(source_dict, "id", ""), "")
    isempty(spec_id) && return nothing
    lock(_WORKBENCH_LOCK) do
        haskey(_WORKBENCH_IMPORTED_SPECS, spec_id) && return _WORKBENCH_IMPORTED_SPECS[spec_id]
    end
    manifest_path = _as_string(get(source_dict, "manifestPath", ""), "")
    if !isempty(manifest_path) && isfile(manifest_path)
        source_dict = _manifest_import_source(manifest_path, _load_workbench_model_manifest(manifest_path); id_override=spec_id)
    end
    file_path = _as_string(get(source_dict, "filePath", ""), "")
    constructor_name = _as_string(get(source_dict, "constructorName", ""), "")
    isempty(file_path) && return nothing
    isempty(constructor_name) && return nothing
    return only(_commit_imported_specs!([_register_imported_source(source_dict)]))
end


function _serialize_continuation_config(config::ContinuationConfig)
    Dict(
        "p_min" => config.p_min,
        "p_max" => config.p_max,
        "ds" => config.ds,
        "dsmax" => config.dsmax,
        "dsmin" => config.dsmin,
        "max_steps" => config.max_steps,
        "newton_tol" => config.newton_tol,
        "newton_max_iter" => config.newton_max_iter,
        "detect_bifurcation" => config.detect_bifurcation,
        "param_index" => config.param_index,
        "linked_param_indices" => copy(config.linked_param_indices),
        "a" => config.a,
        "detect_fold" => config.detect_fold,
        "save_sol_every_step" => config.save_sol_every_step,
        "ode_jacobian_method" => string(config.ode_jacobian_method)
    )
end

function _deserialize_continuation_config(data::AbstractDict{<:AbstractString, <:Any})
    ContinuationConfig(
        p_min=_as_float(get(data, "p_min", 0.0), 0.0),
        p_max=_as_float(get(data, "p_max", 1.0), 1.0),
        ds=_as_float(get(data, "ds", 0.01), 0.01),
        dsmax=_as_float(get(data, "dsmax", 0.05), 0.05),
        dsmin=_as_float(get(data, "dsmin", 1e-6), 1e-6),
        max_steps=_as_int(get(data, "max_steps", 600), 600),
        newton_tol=_as_float(get(data, "newton_tol", 1e-8), 1e-8),
        newton_max_iter=_as_int(get(data, "newton_max_iter", 30), 30),
        detect_bifurcation=_as_int(get(data, "detect_bifurcation", 1), 1),
        param_index=_as_int(get(data, "param_index", 1), 1),
        linked_param_indices=_as_int_vector(get(data, "linked_param_indices", Int[]), Int[]),
        a=_as_float(get(data, "a", 0.5), 0.5),
        detect_fold=_as_bool(get(data, "detect_fold", true), true),
        save_sol_every_step=_as_int(get(data, "save_sol_every_step", 1), 1),
        ode_jacobian_method=Symbol(_as_string(get(data, "ode_jacobian_method", "finite_difference"), "finite_difference"))
    )
end



function _serialize_branch_entry(entry::WorkbenchBranchEntry)
    Dict(
        "id" => entry.id,
        "branch" => _serialize_branch_result(entry.branch),
        "source" => entry.source,
        "notes" => copy(entry.notes),
        "metadata" => _plain(entry.metadata)
    )
end

function _deserialize_branch_entry(data::AbstractDict{<:AbstractString, <:Any})
    entry = _branch_entry(
        _deserialize_branch_result(data["branch"]);
        source=_as_string(get(data, "source", "initial"), "initial"),
        notes=[String(item) for item in get(data, "notes", String[])],
        metadata=_jsonish_dict(get(data, "metadata", Dict{String, Any}()))
    )
    entry.id = _as_string(get(data, "id", entry.id), entry.id)
    return entry
end

function _serialize_snapshot(snapshot::WorkbenchSnapshot)
    Dict(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => _serialize_timestamp(snapshot.created_at),
        "branches" => [_serialize_branch_entry(entry) for entry in snapshot.branches],
        "refinementSummary" => _plain(snapshot.refinement_summary)
    )
end

function _deserialize_snapshot(data::AbstractDict{<:AbstractString, <:Any})
    WorkbenchSnapshot(
        _as_string(get(data, "id", string(uuid4())), string(uuid4())),
        _as_string(get(data, "label", "Snapshot"), "Snapshot"),
        WorkbenchBranchEntry[_deserialize_branch_entry(entry) for entry in get(data, "branches", Any[])],
        _deserialize_timestamp(get(data, "createdAt", _serialize_timestamp(now()))),
        Dict{String, Any}[_jsonish_dict(item) for item in get(data, "refinementSummary", Any[])]
    )
end


function _serialize_lyapunov_diagram_result(result::LyapunovDiagramResult)
    Dict(
        "params" => copy(result.params),
        "exponents" => copy(result.exponents),
        "classifications" => String[String(item) for item in result.classifications],
        "estimationStatuses" => String[String(item) for item in result.estimation_statuses],
        "sampleCounts" => copy(result.sample_counts),
        "neutralTolerance" => result.neutral_tolerance,
        "systemName" => result.system_name,
        "paramName" => String(result.param_name),
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _deserialize_lyapunov_diagram_result(data::AbstractDict{<:AbstractString, <:Any})
    LyapunovDiagramResult(
        Float64[_as_float(v) for v in get(data, "params", Float64[])],
        Float64[_as_float(v) for v in get(data, "exponents", Float64[])],
        Symbol[Symbol(_as_string(v, "unresolved")) for v in get(data, "classifications", String[])],
        Symbol[Symbol(_as_string(v, "uncomputed")) for v in get(data, "estimationStatuses", String[])],
        Int[_as_int(v, 0) for v in get(data, "sampleCounts", Int[])],
        _as_float(get(data, "neutralTolerance", 1e-3), 1e-3),
        _as_string(get(data, "systemName", ""), ""),
        Symbol(_as_string(get(data, "paramName", "p"), "p")),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _serialize_basins_result(result::BasinsResult)
    Dict(
        "xGrid" => copy(result.x_grid),
        "yGrid" => copy(result.y_grid),
        "periodicity" => Array(result.periodicity),
        "bifParam" => result.bif_param,
        "maxPeriod" => result.max_period,
        "systemName" => result.system_name,
        "timestamp" => _serialize_timestamp(result.timestamp),
        "xIndex" => result.x_index,
        "yIndex" => result.y_index,
        "icTemplate" => copy(result.ic_template)
    )
end

function _deserialize_basins_result(data::AbstractDict{<:AbstractString, <:Any})
    BasinsResult(
        Float64[_as_float(v) for v in data["xGrid"]],
        Float64[_as_float(v) for v in data["yGrid"]],
        _deserialize_int_grid(data["periodicity"]),
        _as_float(get(data, "bifParam", 0.0), 0.0),
        _as_int(get(data, "maxPeriod", 0), 0),
        _as_string(get(data, "systemName", ""), ""),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now()))),
        _as_int(get(data, "xIndex", 1), 1),
        _as_int(get(data, "yIndex", 2), 2),
        Float64[_as_float(v) for v in get(data, "icTemplate", Float64[])]
    )
end

function _deserialize_int_grid(raw)
    if raw isa AbstractMatrix
        return map(value -> Int(_as_int(value, 0)), raw)
    elseif raw isa AbstractVector
        isempty(raw) && return zeros(Int, 0, 0)
        first_item = first(raw)
        if first_item isa AbstractVector
            rows = [Int[_as_int(value, 0) for value in row] for row in raw]
            return reduce(vcat, [reshape(row, 1, :) for row in rows])
        end
        return reshape(Int[_as_int(value, 0) for value in raw], :, 1)
    end
    error("Unsupported integer grid payload of type $(typeof(raw)).")
end

function _serialize_lyapunov_field_result(result::LyapunovFieldResult)
    Dict(
        "aGrid" => copy(result.a_grid),
        "bGrid" => copy(result.b_grid),
        "exponents" => Array(result.exponents),
        "classificationStatusCodes" => Array(result.classification_status_codes),
        "estimationStatusCodes" => Array(result.estimation_status_codes),
        "sampleCounts" => Array(result.sample_counts),
        "neutralTolerance" => result.neutral_tolerance,
        "systemName" => result.system_name,
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _deserialize_lyapunov_field_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = get(data, "paramNames", ["a", "b"])
    return LyapunovFieldResult(
        Float64[_as_float(v) for v in get(data, "aGrid", Float64[])],
        Float64[_as_float(v) for v in get(data, "bGrid", Float64[])],
        _matrix_from_rows(get(data, "exponents", Any[]), Float64),
        _deserialize_int_grid(get(data, "classificationStatusCodes", Any[])),
        _deserialize_int_grid(get(data, "estimationStatusCodes", Any[])),
        _deserialize_int_grid(get(data, "sampleCounts", Any[])),
        _as_float(get(data, "neutralTolerance", 1e-3), 1e-3),
        _as_string(get(data, "systemName", ""), ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _serialize_map_result(result::BifurcationMapResult)
    Dict(
        "aGrid" => copy(result.a_grid),
        "bGrid" => copy(result.b_grid),
        "periodicity" => Array(result.periodicity),
        "maxPeriod" => result.max_period,
        "systemName" => result.system_name,
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "timestamp" => _serialize_timestamp(result.timestamp),
        "lyapunov" => isnothing(result.lyapunov) ? nothing : _serialize_lyapunov_field_result(result.lyapunov)
    )
end

function _deserialize_map_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = get(data, "paramNames", ["a", "b"])
    lyapunov_raw = get(data, "lyapunov", nothing)
    BifurcationMapResult(
        Float64[_as_float(v) for v in data["aGrid"]],
        Float64[_as_float(v) for v in data["bGrid"]],
        _deserialize_int_grid(data["periodicity"]),
        _as_int(get(data, "maxPeriod", 0), 0),
        _as_string(get(data, "systemName", ""), ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now()))),
        lyapunov_raw isa AbstractDict ? _deserialize_lyapunov_field_result(lyapunov_raw) : nothing
    )
end

function _serialize_phase_portrait_result(result::PhasePortraitResult)
    Dict(
        "t" => copy(result.t),
        "trajectory" => Array(result.trajectory),
        "poincarePoints" => Array(result.poincare_points),
        "params" => copy(result.params),
        "systemName" => result.system_name,
        "stateNames" => String.(result.state_names),
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _serialize_power_spectrum_result(result::PowerSpectrumResult)
    Dict(
        "t" => copy(result.t),
        "signal" => copy(result.signal),
        "frequency" => copy(result.frequency),
        "power" => copy(result.power),
        "params" => copy(result.params),
        "stateIndex" => result.state_index,
        "systemName" => result.system_name,
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _matrix_from_rows(rows, ::Type{T}=Float64) where T
    rows isa AbstractMatrix && return T.(rows)
    rows_vec = collect(rows)
    isempty(rows_vec) && return Matrix{T}(undef, 0, 0)
    return T.(reduce(hcat, [T[_as_float(v) for v in row] for row in rows_vec])')
end

function _deserialize_phase_portrait_result(data::AbstractDict{<:AbstractString, <:Any})
    trajectory = _matrix_from_rows(get(data, "trajectory", Any[]), Float64)
    poincare_points = _matrix_from_rows(get(data, "poincarePoints", Any[]), Float64)
    state_names = Symbol[Symbol(_as_string(v, "")) for v in get(data, "stateNames", String[])]
    isempty(state_names) && (state_names = _default_state_names(size(trajectory, 2)))
    PhasePortraitResult(
        Float64[_as_float(v) for v in get(data, "t", Float64[])],
        trajectory,
        poincare_points,
        Float64[_as_float(v) for v in get(data, "params", Float64[])],
        _as_string(get(data, "systemName", ""), ""),
        state_names,
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _deserialize_power_spectrum_result(data::AbstractDict{<:AbstractString, <:Any})
    PowerSpectrumResult(
        Float64[_as_float(v) for v in get(data, "t", Float64[])],
        Float64[_as_float(v) for v in get(data, "signal", Float64[])],
        Float64[_as_float(v) for v in get(data, "frequency", Float64[])],
        Float64[_as_float(v) for v in get(data, "power", Float64[])],
        Float64[_as_float(v) for v in get(data, "params", Float64[])],
        _as_int(get(data, "stateIndex", 1), 1),
        _as_string(get(data, "systemName", ""), ""),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _serialize_codim2_curve_result(result::Codim2CurveResult)
    Dict(
        "primaryValues" => copy(result.primary_values),
        "secondaryValues" => copy(result.secondary_values),
        "validMask" => collect(result.valid_mask),
        "rawCandidates" => [copy(row) for row in result.raw_candidates],
        "candidateSources" => String[String(item) for item in result.candidate_sources],
        "sliceStatuses" => String[String(item) for item in result.slice_statuses],
        "sliceMessages" => copy(result.slice_messages),
        "slicePointCounts" => copy(result.slice_point_counts),
        "sliceSpecialPointCounts" => copy(result.slice_special_point_counts),
        "bifurcationKind" => String(result.bifurcation_kind),
        "period" => result.period,
        "systemName" => result.system_name,
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "engine" => String(result.engine),
        "trackingAnchor" => result.tracking_anchor,
        "trackingTolerance" => result.tracking_tolerance,
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _deserialize_codim2_curve_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = get(data, "paramNames", ["a", "b"])
    Codim2CurveResult(
        Float64[_as_float(v) for v in get(data, "primaryValues", Float64[])],
        Float64[_as_float(v) for v in get(data, "secondaryValues", Float64[])],
        BitVector(Bool[_as_bool(v, false) for v in get(data, "validMask", Bool[])]),
        [Float64[_as_float(v) for v in row] for row in get(data, "rawCandidates", Any[])],
        Symbol[Symbol(_as_string(v, "none")) for v in get(data, "candidateSources", String[])],
        Symbol[Symbol(_as_string(v, "not_run")) for v in get(data, "sliceStatuses", String[])],
        String[_as_string(v, "") for v in get(data, "sliceMessages", String[])],
        Int[_as_int(v, 0) for v in get(data, "slicePointCounts", Int[])],
        Int[_as_int(v, 0) for v in get(data, "sliceSpecialPointCounts", Int[])],
        Symbol(_as_string(get(data, "bifurcationKind", "pd"), "pd")),
        _as_int(get(data, "period", 1), 1),
        _as_string(get(data, "systemName", ""), ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        Symbol(_as_string(get(data, "engine", "slice_tracking"), "slice_tracking")),
        _as_float(get(data, "trackingAnchor", 0.0), 0.0),
        _as_float(get(data, "trackingTolerance", 0.0), 0.0),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end


function _serialize_session_data(session::WorkbenchSession)
    if session.analysis_type == "atlas"
        return Dict(
            "brute_force" => _serialize_bruteforce_result(session.data["brute_force"]),
            "atlas_result" => _serialize_atlas_result(session.data["atlas_result"]),
            "cont_config" => _serialize_continuation_config(session.data["cont_config"]),
            "search_min" => copy(session.data["search_min"]),
            "search_max" => copy(session.data["search_max"]),
            "periods" => copy(session.data["periods"]),
            "coverage_summary" => _plain(session.data["coverage_summary"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", session.data["atlas_result"].diagnostics))
        )
    elseif session.analysis_type == "brute_force"
        return Dict(
            "brute_force" => _serialize_bruteforce_result(session.data["brute_force"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "lyapunov_diagram"
        return Dict("lyapunov_diagram" => _serialize_lyapunov_diagram_result(session.data["lyapunov_diagram"]))
    elseif session.analysis_type == "lyapunov_field"
        return Dict(
            "lyapunov_field" => _serialize_lyapunov_field_result(session.data["lyapunov_field"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "codim2_curves"
        return Dict(
            "bifurcation_map" => _serialize_map_result(session.data["bifurcation_map"]),
            "codim2_curves" => [_serialize_codim2_curve_result(item) for item in get(session.data, "codim2_curves", Codim2CurveResult[])],
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "phase_portrait"
        return Dict("phase_portrait" => _serialize_phase_portrait_result(session.data["phase_portrait"]))
    elseif session.analysis_type == "power_spectrum"
        return Dict(
            "power_spectrum" => [_serialize_power_spectrum_result(item) for item in get(session.data, "power_spectrum", PowerSpectrumResult[])],
            "spectrum_param_name" => String(get(session.data, "spectrum_param_name", Symbol("p"))),
            "spectrum_param_values" => copy(get(session.data, "spectrum_param_values", Float64[]))
        )
    elseif session.analysis_type == "skeleton"
        return Dict("skeleton" => _plain(session.data["skeleton"]), "skeleton_param" => session.data["skeleton_param"])
    elseif session.analysis_type == "basins"
        return Dict(
            "basins" => _serialize_basins_result(session.data["basins"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "bifurcation_map"
        return Dict(
            "bifurcation_map" => _serialize_map_result(session.data["bifurcation_map"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    end
    return Dict{String, Any}()
end

function _deserialize_session_data(analysis_type::String, data::AbstractDict{<:AbstractString, <:Any})
    if analysis_type == "atlas"
        brute_force = _deserialize_bruteforce_result(data["brute_force"])
        atlas_result = _deserialize_atlas_result(_jsonish_dict(get(data, "atlas_result", Dict{String, Any}())); brute_force=brute_force)
        return Dict(
            "brute_force" => brute_force,
            "atlas_result" => atlas_result,
            "cont_config" => _deserialize_continuation_config(_jsonish_dict(get(data, "cont_config", Dict{String, Any}()))),
            "search_min" => _as_float_vector(get(data, "search_min", Float64[]), Float64[]),
            "search_max" => _as_float_vector(get(data, "search_max", Float64[]), Float64[]),
            "periods" => _as_int_vector(get(data, "periods", Int[]), Int[]),
            "coverage_summary" => _jsonish_dict(get(data, "coverage_summary", Dict{String, Any}())),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", atlas_result.diagnostics))
        )
    elseif analysis_type == "brute_force"
        return Dict(
            "brute_force" => _deserialize_bruteforce_result(data["brute_force"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "lyapunov_diagram"
        return Dict("lyapunov_diagram" => _deserialize_lyapunov_diagram_result(data["lyapunov_diagram"]))
    elseif analysis_type == "lyapunov_field"
        return Dict(
            "lyapunov_field" => _deserialize_lyapunov_field_result(data["lyapunov_field"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "codim2_curves"
        return Dict(
            "bifurcation_map" => _deserialize_map_result(data["bifurcation_map"]),
            "codim2_curves" => Codim2CurveResult[_deserialize_codim2_curve_result(item) for item in get(data, "codim2_curves", Any[])],
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "phase_portrait"
        return Dict("phase_portrait" => _deserialize_phase_portrait_result(data["phase_portrait"]))
    elseif analysis_type == "power_spectrum"
        return Dict(
            "power_spectrum" => PowerSpectrumResult[_deserialize_power_spectrum_result(item) for item in get(data, "power_spectrum", Any[])],
            "spectrum_param_name" => Symbol(_as_string(get(data, "spectrum_param_name", "p"), "p")),
            "spectrum_param_values" => Float64[_as_float(v) for v in get(data, "spectrum_param_values", Float64[])]
        )
    elseif analysis_type == "skeleton"
        return Dict("skeleton" => [_jsonish_dict(item) for item in get(data, "skeleton", Any[])], "skeleton_param" => _as_float(get(data, "skeleton_param", 0.0), 0.0))
    elseif analysis_type == "basins"
        return Dict(
            "basins" => _deserialize_basins_result(data["basins"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "bifurcation_map"
        return Dict(
            "bifurcation_map" => _deserialize_map_result(data["bifurcation_map"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    end
    return Dict{String, Any}()
end

function _serialize_workbench_session(session::WorkbenchSession)
    Dict(
        "id" => session.id,
        "analysis_type" => session.analysis_type,
        "system_key" => session.system_key,
        "system_label" => session.system_label,
        "system_options" => _plain(session.system_options),
        "import_source" => _plain(session.import_source),
        "base_params" => copy(session.base_params),
        "run_config" => _plain(session.run_config),
        "data" => _serialize_session_data(session),
        "history" => [_serialize_snapshot(snapshot) for snapshot in session.history],
        "current_snapshot" => isnothing(session.current_snapshot) ? nothing : _serialize_snapshot(session.current_snapshot),
        "preview_snapshot" => isnothing(session.preview_snapshot) ? nothing : _serialize_snapshot(session.preview_snapshot),
        "saved_file" => session.saved_file,
        "analysis_runtime_ms" => session.analysis_runtime_ms,
        "preview_runtime_ms" => session.preview_runtime_ms,
        "log_file" => session.log_file,
        "result_file" => session.result_file,
        "cache_key" => session.cache_key,
        "cache_hit" => session.cache_hit,
        "ui_state" => _plain(session.ui_state)
    )
end

function _history_sidecar_path(base_path::String, snapshot_id::String)
    base, ext = splitext(base_path)
    return "$(base).history.$(snapshot_id).jld2"
end

function _write_history_sidecar(snapshot::WorkbenchSnapshot, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    jldsave(file_path; snapshot=_serialize_snapshot(snapshot))
    return file_path
end

function _hydrate_history_snapshot!(snapshot::WorkbenchSnapshot)
    lazy_meta = _lazy_history_metadata(snapshot)
    isnothing(lazy_meta) && return snapshot
    sidecar = _as_string(get(lazy_meta, "sidecarFile", ""), "")
    isempty(sidecar) && error("History snapshot '$(snapshot.label)' has no sidecar file recorded; cannot hydrate.")
    isfile(sidecar) || error("History sidecar file '$sidecar' is missing.")
    raw = JLD2.load(sidecar, "snapshot")
    hydrated = _deserialize_snapshot(raw)
    snapshot.branches = hydrated.branches
    snapshot.refinement_summary = hydrated.refinement_summary
    return snapshot
end

function _lazy_history_snapshot(manifest_entry::AbstractDict{<:AbstractString, <:Any})
    branch_count = _as_int(get(manifest_entry, "branchCount", 0), 0)
    sidecar = _as_string(get(manifest_entry, "sidecarFile", ""), "")
    label = _as_string(get(manifest_entry, "label", "Snapshot"), "Snapshot")
    raw_id = get(manifest_entry, "id", nothing)
    snap_id = (raw_id isa AbstractString && !isempty(raw_id)) ? String(raw_id) : string(uuid4())
    created_at = _deserialize_timestamp(get(manifest_entry, "createdAt", _serialize_timestamp(now())))
    lazy_marker = Dict{String, Any}("__lazy__" => Dict{String, Any}(
        "branchCount" => branch_count,
        "sidecarFile" => sidecar
    ))
    WorkbenchSnapshot(snap_id, label, WorkbenchBranchEntry[], created_at, Dict{String, Any}[lazy_marker])
end

function _serialize_workbench_session_with_sidecars!(session::WorkbenchSession, file_path::String)
    history_manifest = Dict{String, Any}[]
    for snap in session.history
        sidecar = _history_sidecar_path(file_path, snap.id)
        lazy_meta = _lazy_history_metadata(snap)
        if isnothing(lazy_meta)
            _write_history_sidecar(snap, sidecar)
            branch_count = length(snap.branches)
        else
            previous_sidecar = _as_string(get(lazy_meta, "sidecarFile", ""), "")
            if previous_sidecar != sidecar && !isempty(previous_sidecar) && isfile(previous_sidecar)
                cp(previous_sidecar, sidecar; force=true)
            elseif !isfile(sidecar)
                _hydrate_history_snapshot!(snap)
                _write_history_sidecar(snap, sidecar)
            end
            branch_count = _as_int(get(lazy_meta, "branchCount", 0), 0)
            lazy_meta["sidecarFile"] = sidecar
        end
        push!(history_manifest, Dict{String, Any}(
            "id" => snap.id,
            "label" => snap.label,
            "createdAt" => _serialize_timestamp(snap.created_at),
            "branchCount" => branch_count,
            "sidecarFile" => sidecar
        ))
    end
    main = _serialize_workbench_session(session)
    main["history"] = Any[]
    main["history_manifest"] = history_manifest
    main["schema_version"] = 2
    return main
end

function _deserialize_workbench_session(data::AbstractDict{<:AbstractString, <:Any})
    import_source = _jsonish_dict(get(data, "import_source", Dict{String, Any}()))
    !isempty(import_source) && _ensure_imported_spec(import_source)
    system_key = _as_string(get(data, "system_key", ""), "")
    system_options = _jsonish_dict(get(data, "system_options", Dict{String, Any}()))
    sys, resolved_options = _instantiate_workbench_system(system_key, system_options)
    schema_version = _as_int(get(data, "schema_version", 1), 1)
    history = if schema_version >= 2 && haskey(data, "history_manifest")
        WorkbenchSnapshot[_lazy_history_snapshot(_jsonish_dict(entry)) for entry in get(data, "history_manifest", Any[])]
    else
        WorkbenchSnapshot[_deserialize_snapshot(snapshot) for snapshot in get(data, "history", Any[])]
    end
    WorkbenchSession(
        _as_string(get(data, "id", string(uuid4())), string(uuid4())),
        _as_string(get(data, "analysis_type", "atlas"), "atlas"),
        system_key,
        _as_string(get(data, "system_label", sys.name), sys.name),
        sys,
        resolved_options,
        import_source,
        _as_float_vector(get(data, "base_params", Float64[]), Float64[]),
        _jsonish_dict(get(data, "run_config", Dict{String, Any}())),
        _deserialize_session_data(_as_string(get(data, "analysis_type", "atlas"), "atlas"), get(data, "data", Dict{String, Any}())),
        history,
        isnothing(get(data, "current_snapshot", nothing)) ? nothing : _deserialize_snapshot(data["current_snapshot"]),
        isnothing(get(data, "preview_snapshot", nothing)) ? nothing : _deserialize_snapshot(data["preview_snapshot"]),
        get(data, "saved_file", nothing),
        _as_float(get(data, "analysis_runtime_ms", 0.0), 0.0),
        _as_float(get(data, "preview_runtime_ms", 0.0), 0.0),
        get(data, "log_file", nothing),
        get(data, "result_file", nothing),
        get(data, "cache_key", nothing),
        _as_bool(get(data, "cache_hit", false), false),
        _jsonish_dict(get(data, "ui_state", Dict{String, Any}()))
    )
end

function _write_workbench_result(session::WorkbenchSession, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    payload = _serialize_workbench_session(session)
    payload["saved_file"] = nothing
    payload["log_file"] = nothing
    payload["result_file"] = file_path
    payload["cache_hit"] = false
    jldsave(file_path; session=payload)
    return file_path
end

function _load_workbench_result(file_path::String; log_file::Union{Nothing, String}=nothing)
    raw = JLD2.load(file_path, "session")
    session = _deserialize_workbench_session(raw)
    session.id = string(uuid4())
    session.saved_file = nothing
    session.preview_snapshot = nothing
    session.preview_runtime_ms = 0.0
    session.log_file = isnothing(log_file) ? get(raw, "log_file", nothing) : log_file
    session.result_file = file_path
    session.cache_hit = true
    _ensure_session_log_file!(session, "Loaded result cache from $(file_path).")
    return session
end

function _save_workbench_session(session::WorkbenchSession, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    payload = _serialize_workbench_session_with_sidecars!(session, file_path)
    jldsave(file_path; session=payload)
    session.saved_file = file_path
    return file_path
end

function _load_workbench_session(file_path::String)
    raw = JLD2.load(file_path, "session")
    session = _deserialize_workbench_session(raw)
    session.id = string(uuid4())
    session.saved_file = file_path
    isnothing(session.result_file) && (session.result_file = file_path)
    _ensure_session_log_file!(session, "Loaded session from $(file_path).")
    return session
end

"""
Make sure the session has a writable `log_file` after load. The per-session log
is the authoritative progress / failure trail per the development guide, and without one
refinements, applies, discards, and route-level errors all happen silently.
Three cases:

  - `session.log_file` is already a valid path → reuse it (the next append will
    re-create the file if it had been deleted). This is the desired behaviour
    for user-saved sessions: refinement activity is appended to the original log.
  - `session.log_file` is `nothing` (result-cache files blank it on write) or
    empty → assign a freshly-stamped path so this session has somewhere to
    write. The path uses the session's new id, so reloads don't collide.
  - The original path is on a filesystem we can't write to (e.g. a session
    moved between machines) → leave the path as-is; `open(path, "a")` will
    error on first use, surfacing the problem instead of silently swallowing.

`provenance` is appended as the first log line of the (possibly new) file so
the trail self-describes where the session came from.
"""
function _ensure_session_log_file!(session::WorkbenchSession, provenance::AbstractString)
    if isnothing(session.log_file) || isempty(session.log_file)
        session.log_file = _workbench_log_path(session.id, session.analysis_type, session.system_key)
    end
    _append_workbench_log(session.log_file, provenance)
    return session
end

function _restore_snapshot!(session::WorkbenchSession, snapshot_id::String)
    idx = findfirst(snapshot -> snapshot.id == snapshot_id, session.history)
    isnothing(idx) && error("Unknown snapshot '$snapshot_id'.")
    target = session.history[idx]
    _hydrate_history_snapshot!(target)
    !isnothing(session.current_snapshot) && push!(session.history, session.current_snapshot)
    session.current_snapshot = target
    deleteat!(session.history, idx)
    session.preview_snapshot = nothing
    session.preview_runtime_ms = 0.0
    _prune_session_trace_cache!(session)
    return session
end

function _api_error(message::AbstractString; status::Int=400)
    HTTP.Response(status, ["Content-Type" => "application/json"], JSON3.write(Dict("error" => String(message))))
end

_api_response(data; status::Int=200) = HTTP.Response(status, ["Content-Type" => "application/json"], JSON3.write(_json_safe(data)))

function _asset_mime_type(path::AbstractString)
    endswith(path, ".html") && return "text/html; charset=utf-8"
    endswith(path, ".js") && return "application/javascript; charset=utf-8"
    endswith(path, ".css") && return "text/css; charset=utf-8"
    endswith(path, ".json") && return "application/json; charset=utf-8"
    endswith(path, ".svg") && return "image/svg+xml"
    return "text/plain; charset=utf-8"
end

function _static_asset_response(path::AbstractString)
    relative = isempty(path) || path == "/" ? "index.html" : lstrip(path, '/')
    relative = relative == "favicon.ico" ? "favicon.svg" : relative
    relative = startswith(relative, "assets/") ? relative[8:end] : relative
    candidate = normpath(joinpath(_WORKBENCH_ASSET_DIR, relative))
    startswith(candidate, _WORKBENCH_ASSET_DIR) || return HTTP.Response(403, "Forbidden")
    isfile(candidate) || return HTTP.Response(404, "Not found")
    HTTP.Response(200, ["Content-Type" => _asset_mime_type(candidate)], read(candidate))
end

function _session_from_path(parts)
    length(parts) >= 3 || error("Session id missing from request path.")
    session_id = parts[3]
    lock(_WORKBENCH_LOCK) do
        haskey(_WORKBENCH_SESSIONS, session_id) || error("Unknown session '$session_id'.")
        return _WORKBENCH_SESSIONS[session_id]
    end
end

function _api_handler(req::HTTP.Request)
    try
        path = HTTP.URIs.URI(req.target).path
        path == "/api/health" && return _api_response(Dict("ok" => true))
        path == "/api/analyses" && return _api_response(Dict(
            "items" => _workbench_analysis_specs(),
            "optionSchema" => _workbench_analysis_option_schema()
        ))
        path == "/api/systems" && return _api_response(Dict("items" => _workbench_system_specs()))
        if req.method == "GET" && path == "/api/runs/active-progress"
            return _api_response(_workbench_active_progress())
        end
        if req.method == "POST" && path == "/api/runs/abort"
            aborted = _request_workbench_abort()
            return _api_response(Dict("requested" => aborted))
        end

        parts = split(path, '/'; keepempty=false)
        if req.method == "POST" && path == "/api/systems/import"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            imported = _register_imported_systems(payload)
            systems = Vector{Any}(get(imported, "systems", Any[]))
            return _api_response(Dict(
                "system" => first(systems),
                "systems" => systems,
                "errors" => get(imported, "errors", Dict{String, Any}[]),
                "importedCount" => _as_int(get(imported, "importedCount", length(systems)), length(systems)),
                "skippedCount" => _as_int(get(imported, "skippedCount", 0), 0),
                "items" => _workbench_system_specs()
            ))
        elseif req.method == "POST" && path == "/api/cache/clear"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            scope = _as_string(get(payload, "scope", "matching"), "matching")
            request_payload = _plain(get(payload, "payload", Dict{String, Any}()))
            cleared = _clear_workbench_cache(request_payload; scope=scope)
            return _api_response(Dict("cleared" => cleared))
        elseif req.method == "POST" && path == "/api/suggestions/skeleton-params"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            suggestion = _suggest_skeleton_params_from_payload(payload)
            return _api_response(Dict("suggestion" => suggestion))
        elseif req.method == "POST" && path == "/api/sessions/load"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            file_path = _as_string(get(payload, "filePath", ""), "")
            isempty(file_path) && error("Provide a file path to load a persisted session.")
            session = _load_workbench_session(file_path)
            lock(_WORKBENCH_LOCK) do
                _WORKBENCH_SESSIONS[session.id] = session
            end
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && path == "/api/runs"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            local session
            try
                session = _run_workbench_analysis(payload)
            catch err
                # Clean abort: no partial session is stored and the previous session
                # (if any) is left untouched on the client.
                err isa WorkbenchAbortedError && return _api_response(Dict("aborted" => true))
                rethrow()
            end
            lock(_WORKBENCH_LOCK) do
                _WORKBENCH_SESSIONS[session.id] = session
            end
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "GET" && length(parts) == 3 && parts[1] == "api" && parts[2] == "runs"
            session = _session_from_path(parts)
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "save"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            file_path = _as_string(get(payload, "filePath", ""), "")
            isempty(file_path) && error("Provide a file path for the session save operation.")
            session = _session_from_path(parts)
            session.ui_state = _jsonish_dict(get(payload, "uiState", session.ui_state))
            _save_workbench_session(session, file_path)
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "export"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            session = _session_from_path(parts)
            return _run_backend_heatmap_export(session, payload)
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "preview"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            session = _session_from_path(parts)
            log = isnothing(session.log_file) ? nothing : _workbench_logger(session.log_file)
            preview_started_ns = time_ns()
            preview = _create_preview_snapshot(session, payload; log=log)
            lock(_WORKBENCH_LOCK) do
                session.preview_snapshot = preview
                _record_preview_runtime!(session, (time_ns() - preview_started_ns) / 1.0e6)
            end
            return _api_response(Dict("session" => _session_payload(session; omit_current_snapshot=true)))
        elseif req.method == "POST" && length(parts) == 4 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "restore"
            payload = isempty(req.body) ? Dict{String, Any}() : _plain(JSON3.read(String(req.body)))
            snapshot_id = _as_string(get(payload, "snapshotId", ""), "")
            isempty(snapshot_id) && error("Select a snapshot to restore.")
            session = _session_from_path(parts)
            lock(_WORKBENCH_LOCK) do
                _restore_snapshot!(session, snapshot_id)
            end
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 5 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "preview" && parts[5] == "apply"
            session = _session_from_path(parts)
            isnothing(session.preview_snapshot) && error("No preview is available to apply.")
            !isnothing(session.log_file) && _append_workbench_log(session.log_file, "Applying preview snapshot '$(session.preview_snapshot.label)' to current state.")
            lock(_WORKBENCH_LOCK) do
                _apply_preview_snapshot!(session)
                _persist_applied_preview_result!(session; log=isnothing(session.log_file) ? nothing : _workbench_logger(session.log_file))
            end
            return _api_response(Dict("session" => _session_payload(session)))
        elseif req.method == "POST" && length(parts) == 5 && parts[1] == "api" && parts[2] == "runs" && parts[4] == "preview" && parts[5] == "discard"
            session = _session_from_path(parts)
            !isnothing(session.log_file) && !isnothing(session.preview_snapshot) && _append_workbench_log(session.log_file, "Discarded preview snapshot '$(session.preview_snapshot.label)'.")
            lock(_WORKBENCH_LOCK) do
                _discard_preview_snapshot!(session)
            end
            return _api_response(Dict("session" => _session_payload(session)))
        end

        return HTTP.Response(404, "Not found")
    catch err
        bt = catch_backtrace()
        detailed = sprint(io -> showerror(io, err, bt))
        # Best-effort: when the URL identifies a session, append the error to
        # that session's per-run log so the per-session log file remains the
        # authoritative progress/failure trail (as the development guide promises). The
        # logging path must never mask the original error.
        try
            path = HTTP.URIs.URI(req.target).path
            parts = split(path, '/'; keepempty=false)
            if length(parts) >= 3 && parts[1] == "api" && parts[2] == "runs"
                session_id = String(parts[3])
                session = lock(_WORKBENCH_LOCK) do
                    get(_WORKBENCH_SESSIONS, session_id, nothing)
                end
                if !isnothing(session) && !isnothing(session.log_file)
                    _append_workbench_log(session.log_file, "ERROR: $(detailed)")
                end
            end
        catch
        end
        status = err isa WorkbenchBusyError ? 409 : 500
        return _api_error(sprint(showerror, err); status=status)
    end
end

function _workbench_handler(req::HTTP.Request)
    path = HTTP.URIs.URI(req.target).path
    if startswith(path, "/api/")
        return _api_handler(req)
    end
    return _static_asset_response(path)
end

function _open_browser(url::String)
    cmd = if Sys.isapple()
        `open $(url)`
    elseif Sys.iswindows()
        `cmd /c start "" $(url)`
    else
        `xdg-open $(url)`
    end
    try
        run(cmd)
    catch
        nothing
    end
end

"""
    launch_workbench(; host="127.0.0.1", port=9384, open_browser=true, async=true)

Launch the local browser workbench for interactive brute-force/continuation runs and
manual branch refinement previews.
"""
function launch_workbench(; host::AbstractString="127.0.0.1",
                          port::Integer=9384,
                          open_browser::Bool=true,
                          async::Bool=true,
                          verbose::Bool=false)
    url = "http://$(host):$(port)"
    open_browser && @async _open_browser(url)
    if async
        return HTTP.serve!(_workbench_handler, host, port; verbose=verbose)
    end
    return HTTP.serve(_workbench_handler, host, port; verbose=verbose)
end
