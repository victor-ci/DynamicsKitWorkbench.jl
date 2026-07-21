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
const _WORKBENCH_RESULT_SCHEMA_VERSION = 4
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
