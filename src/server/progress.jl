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

# Runtime artifact directories. Each is overridable by an env var; otherwise it defaults under the
# workbench var dir. Layout: var/output/{logs,results}, var/cache/{grids,sweeps,skeletons}.
_workbench_dir(env_key::AbstractString, default::AbstractString) = normpath(_as_string(get(ENV, env_key, default), default))

_workbench_var_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_VAR_DIR", _WORKBENCH_DEFAULT_VAR_DIR)
_workbench_log_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_LOG_DIR", joinpath(_workbench_var_dir(), "output", "logs"))
_workbench_result_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_RESULT_DIR", joinpath(_workbench_var_dir(), "output", "results"))
_workbench_skeleton_cache_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_SKELETON_CACHE_DIR", joinpath(_workbench_var_dir(), "cache", "skeletons"))
_workbench_grid_cache_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_GRID_CACHE_DIR", joinpath(_workbench_var_dir(), "cache", "grids"))
_workbench_sweep_cache_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_SWEEP_CACHE_DIR", joinpath(_workbench_var_dir(), "cache", "sweeps"))
_workbench_session_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_SESSION_DIR", joinpath(_workbench_var_dir(), "output", "sessions"))
_workbench_upload_dir() = _workbench_dir("BIFURCATIONEXPLORER_WORKBENCH_UPLOAD_DIR", joinpath(_workbench_var_dir(), "output", "uploads"))

