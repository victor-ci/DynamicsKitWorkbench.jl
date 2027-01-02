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
            "forwardDiff" => _workbench_pkg_version_string(ForwardDiff),
            # Mixed in so an `auto`/explicit-vendor `computeBackend` request that resolves to a GPU
            # on one environment and CPU-only on another can never share a result-cache entry: the
            # requested backend string alone (already part of `runConfig` in the cache key) cannot
            # tell those two outcomes apart on its own. "none" (rather than "") keeps every
            # fingerprint value a non-empty string, matching this dict's existing invariant.
            "gpuBackends" => let vendors = sort(String.(available_gpu_backends()))
                isempty(vendors) ? "none" : join(vendors, ",")
            end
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
        source_root = _WORKBENCH_SRC_DIR   # the package src/ tree (entry + server/*.jl backend)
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

# Artifact filenames lead with the (sanitized) system so a system's files group together, then the
# analysis, then a short hash. `_workbench_cache_path_component` sanitizes + disambiguates a label;
# `_WORKBENCH_FILENAME_HASH_LEN` hex of the (already collision-safe) cache key is plenty for a local store.
const _WORKBENCH_FILENAME_HASH_LEN = 16
_short_hash(key::AbstractString) = first(String(key), _WORKBENCH_FILENAME_HASH_LEN)

function _workbench_log_path(session_id::AbstractString, analysis_type::AbstractString, system_key::AbstractString)
    log_dir = _workbench_log_dir()
    stamp = Dates.format(now(), dateformat"yyyymmdd_HHMMSS")
    safe_system = _workbench_cache_path_component(system_key; fallback="system")
    safe_analysis = _workbench_cache_path_component(analysis_type; fallback="analysis")
    short_session = first(replace(String(session_id), '-' => ""), 8)
    joinpath(log_dir, "$(stamp)_$(safe_system)_$(safe_analysis)_$(short_session).log")
end

function _workbench_result_path(cache_key::AbstractString, analysis_type::AbstractString, system_key::AbstractString)
    result_dir = _workbench_result_dir()
    mkpath(result_dir)
    safe_system = _workbench_cache_path_component(system_key; fallback="system")
    safe_analysis = _workbench_cache_path_component(analysis_type; fallback="analysis")
    joinpath(result_dir, "$(safe_system)_$(safe_analysis)_$(_short_hash(cache_key)).jld2")
end

function _workbench_skeleton_cache_path(cache_key::AbstractString, system_key::AbstractString)
    skeleton_cache_dir = _workbench_skeleton_cache_dir()
    mkpath(skeleton_cache_dir)
    safe_system = _workbench_cache_path_component(system_key; fallback="system")
    joinpath(skeleton_cache_dir, "$(safe_system)_$(_short_hash(cache_key)).jld2")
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

# DynamicsKit does not check the length of an initial point on continuous systems.
function _check_initial_point_lengths(sys::DynamicalSystem, run_config::AbstractDict{<:AbstractString, <:Any})
    for key in ("initialPoint", "mapInitialPoint")
        point = _workbench_optional_initial_point_override(run_config; key)
        isnothing(point) || length(point) == sys.dim ||
            error("Initial-point override: $(sys.name) has $(sys.dim) state variables, but $(length(point)) values were given.")
    end
    return nothing
end

function _workbench_solver_name(solver)
    isnothing(solver) && return ""
    return string(typeof(solver))
end

