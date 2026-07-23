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

const _WORKBENCH_ASSET_DIR = joinpath(_WORKBENCH_SRC_DIR, "assets")
const _WORKBENCH_SESSIONS = Dict{String, WorkbenchSession}()
const _WORKBENCH_IMPORTED_SPECS = Dict{String, Dict{String, Any}}()
const _WORKBENCH_LOCK = ReentrantLock()
const _WORKBENCH_LOG_LOCKS = Dict{String, ReentrantLock}()
const _WORKBENCH_LOG_LOCKS_GUARD = ReentrantLock()
const _WORKBENCH_LOG_HANDLES = Dict{String, IOStream}()
const _WORKBENCH_LOG_HANDLES_GUARD = ReentrantLock()
const _WORKBENCH_IMPORTED_MODULES = Dict{String, NamedTuple{(:import_mod, :constructor_cache), Tuple{Module, Dict{String, Any}}}}()
const _WORKBENCH_IMPORTED_MODULES_GUARD = ReentrantLock()
const _WORKBENCH_DEFAULT_VAR_DIR = normpath(joinpath(_WORKBENCH_SRC_DIR, "..", "var"))
const _WORKBENCH_SESSION_FORMAT = "workbench-session-v1"
const _WORKBENCH_RESULT_SCHEMA_VERSION = 5
const _WORKBENCH_GRID_CACHE_SCHEMA = "workbench-grid-cache-v1"
const _WORKBENCH_GRID_CACHE_ALGORITHM_VERSION = 1
const _WORKBENCH_IMPLEMENTATION_FINGERPRINT_VERSION = 1
const _WORKBENCH_TRACE_CACHE = Dict{String, Dict{Tuple{String, UInt64}, Vector}}()
const _WORKBENCH_TRACE_CACHE_LOCK = ReentrantLock()
const _WORKBENCH_RUNTIME_FINGERPRINT_REF = Ref{Union{Nothing, Dict{String, String}}}(nothing)
const _WORKBENCH_RUNTIME_FINGERPRINT_LOCK = ReentrantLock()

# Cache-write in-flight registry: keyed by canonical target file path.
# Registered before the background task is spawned so concurrent identical requests see it immediately.
# Each registration receives a unique monotonic `generation` token; `_complete_cache_write` requires the
# matching token so a timed-out or late background task cannot overwrite a newer registration.
struct CacheWriteEntry
    session_id::String
    generation::UInt64
    queued_at::Float64
    completed_at::Union{Nothing, Float64}
    status::Symbol
    error_message::Union{Nothing, String}
    file_size::Union{Nothing, Int}
end

const _CACHE_WRITE_REGISTRY = Dict{String, CacheWriteEntry}()
const _CACHE_WRITE_REGISTRY_LOCK = ReentrantLock()
const _CACHE_WRITE_GENERATION = Threads.Atomic{UInt64}(0)

# Returns the generation token that must be passed to `_complete_cache_write`.
function _register_cache_write(target_path::String, session_id::String)::UInt64
    gen = Threads.atomic_add!(_CACHE_WRITE_GENERATION, UInt64(1)) + UInt64(1)
    lock(_CACHE_WRITE_REGISTRY_LOCK) do
        _CACHE_WRITE_REGISTRY[target_path] = CacheWriteEntry(session_id, gen, time(), nothing, :pending, nothing, nothing)
    end
    return gen
end

# Only updates the registry when `generation` matches the current entry, preventing
# a stale background task from overwriting a newer registration for the same path.
function _complete_cache_write(target_path::String, generation::UInt64;
        file_size::Union{Nothing, Int}=nothing,
        error_msg::Union{Nothing, String}=nothing)
    status = isnothing(error_msg) ? :complete : :failed
    lock(_CACHE_WRITE_REGISTRY_LOCK) do
        existing = get(_CACHE_WRITE_REGISTRY, target_path, nothing)
        if !isnothing(existing) && existing.generation == generation
            _CACHE_WRITE_REGISTRY[target_path] = CacheWriteEntry(
                existing.session_id, existing.generation,
                existing.queued_at, time(), status, error_msg, file_size)
        end
    end
end

function _cache_write_status(target_path::String)
    lock(_CACHE_WRITE_REGISTRY_LOCK) do
        get(_CACHE_WRITE_REGISTRY, target_path, nothing)
    end
end

function _reported_cache_write_status(target_path::String)
    entry = _cache_write_status(target_path)
    isfile(target_path) || return entry
    now = time()
    return CacheWriteEntry(
        isnothing(entry) ? "" : entry.session_id,
        isnothing(entry) ? UInt64(0) : entry.generation,
        isnothing(entry) ? now : entry.queued_at,
        isnothing(entry) || isnothing(entry.completed_at) ? now : entry.completed_at,
        :complete,
        nothing,
        filesize(target_path),
    )
end

function _prune_cache_write_registry(; ttl_seconds::Float64=3600.0)
    cutoff = time() - ttl_seconds
    lock(_CACHE_WRITE_REGISTRY_LOCK) do
        filter!(kv -> begin
            e = kv.second
            # Pending entries older than ttl are assumed orphaned and pruned.
            e.status == :pending ? e.queued_at > cutoff :
                (!isnothing(e.completed_at) && e.completed_at > cutoff)
        end, _CACHE_WRITE_REGISTRY)
    end
end

function _wait_for_cache_write(target_path::String; timeout_s::Float64=120.0)
    # Existing artifacts were published atomically and are safe to report as complete.
    isfile(target_path) && return _reported_cache_write_status(target_path)
    entry = _cache_write_status(target_path)
    (isnothing(entry) || entry.status != :pending) && return entry
    timed_out = timedwait(timeout_s) do
        isfile(target_path) || begin
            e = _cache_write_status(target_path)
            !isnothing(e) && e.status != :pending
        end
    end
    isfile(target_path) && return _reported_cache_write_status(target_path)
    # After timeout, mark as failed so future callers are not blocked indefinitely.
    # Guard on generation so a newer registration for the same path is never marked failed.
    if timed_out == :timed_out
        lock(_CACHE_WRITE_REGISTRY_LOCK) do
            current = get(_CACHE_WRITE_REGISTRY, target_path, nothing)
            if !isnothing(current) && current.status == :pending &&
                    current.generation == entry.generation
                _CACHE_WRITE_REGISTRY[target_path] = CacheWriteEntry(
                    current.session_id, current.generation, current.queued_at,
                    time(), :failed, "cache write timed out after $(timeout_s)s", nothing)
            end
        end
    end
    return _cache_write_status(target_path)
end

function _wait_for_cache_writes_under(dir::AbstractString; timeout_s::Float64=120.0)
    root = string(normpath(abspath(dir)), Base.Filesystem.path_separator)
    paths = lock(_CACHE_WRITE_REGISTRY_LOCK) do
        String[
            path for (path, entry) in _CACHE_WRITE_REGISTRY
            if entry.status == :pending && startswith(normpath(abspath(path)), root)
        ]
    end
    deadline = time() + timeout_s
    for path in paths
        remaining = deadline - time()
        remaining > 0 || break
        _wait_for_cache_write(path; timeout_s=remaining)
    end
    return nothing
end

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
