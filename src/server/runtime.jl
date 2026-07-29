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
    # The per-file lock prevents interleaved writes. Flushing keeps progress
    # visible while the run is active.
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
    raw_mode = get(run_config, "mapSeedMode", "fixed")
    mode = lowercase(strip(String(raw_mode)))
    mode in ("fixed", "neighbor_full", "neighbor_accelerated") ||
        error("Expected mapSeedMode to be one of fixed, neighbor_full, or neighbor_accelerated; got $(repr(raw_mode)).")
    return mode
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

function _atlas_recon_calibration_from_run_config(run_config::AbstractDict{<:AbstractString, <:Any})
    return _workbench_atlas_recon_calibration_mode(get(run_config, "atlasReconCalibration", "fixed"))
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

"""Whether `key` names CPU or a GPU backend currently available to this process."""
_workbench_test_compute_backend_enabled() =
    lowercase(strip(get(ENV, "DYNAMICSKIT_WORKBENCH_ENABLE_TEST_BACKEND", ""))) in ("1", "true", "yes", "on")

_workbench_known_compute_backend_key(key::AbstractString) =
    key == "cpu" || (_workbench_test_compute_backend_enabled() && key == "_ka_cpu_test") || key in String.(available_gpu_backends())

"""
Normalize the raw `run_config["computeBackend"]` value to lowercase/stripped form. Shared by
`_workbench_compute_backend` and any caller (e.g. the two-trajectory GPU guard in
`_run_lyapunov_field_analysis`) that needs to classify the requested backend as CPU/auto vs. an
explicit vendor pick before DynamicsKit resolves it — keeping the two in lockstep prevents a
differently-cased or whitespace-padded value from being read as CPU/auto by one and as an unknown
vendor by the other.
"""
_workbench_compute_backend_key(run_config::AbstractDict{<:AbstractString, <:Any}, default::AbstractString="cpu") =
    lowercase(strip(_as_string(get(run_config, "computeBackend", default), default)))

"""
Resolve the workbench `computeBackend` run-config key ("cpu" | "auto" | a GPU vendor name, e.g.
"cuda") to a DynamicsKit selector. Vendor names are validated as strings before `Symbol`
conversion; DynamicsKit performs the run-specific eligibility check.
"""
function _workbench_compute_backend(run_config::AbstractDict{<:AbstractString, <:Any})
    key = _workbench_compute_backend_key(run_config)
    isempty(key) && return cpu_backend()
    key == "cpu" && return cpu_backend()
    key == "auto" && return auto_backend()
    _workbench_known_compute_backend_key(key) || throw(ArgumentError(
        "Unknown or unavailable computeBackend $(repr(key)); expected \"cpu\", \"auto\", or one of " *
        "$(sort(String.(available_gpu_backends())))."
    ))
    return gpu_backend(Symbol(key))
end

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
    default_supported = sys isa ContinuousODE ?
        vcat(["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
             isempty(switching_events(sys)) ? String[] : ["filippov_grazing"]) :
        ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"]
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
    elseif key == "cuk_converter"
        resolved = _resolve_numeric_system_options(
            system_options,
            _fourth_order_converter_constructor_defaults(:cuk),
        )
        return _invoke_constructor(cuk_converter, resolved), resolved
    elseif key == "sepic_converter"
        resolved = _resolve_numeric_system_options(
            system_options,
            _fourth_order_converter_constructor_defaults(:sepic),
        )
        return _invoke_constructor(sepic_converter, resolved), resolved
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
