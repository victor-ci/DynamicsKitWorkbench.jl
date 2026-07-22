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

# Sanitize a value (system key, analysis type) into a safe, readable filename component: collapse any
# unsafe characters to '_' and strip leading/trailing separators (so e.g. "../bad:name/x" can never
# escape the cache directory or start with ".."). No disambiguating digest is appended — every cache
# filename also carries a config-derived hash (cache key / family key / session id) that guarantees
# uniqueness, so a label is free to be purely human-facing.
function _workbench_cache_path_component(value::AbstractString; fallback::AbstractString="cache")
    label = replace(String(value), r"[^A-Za-z0-9_.-]+" => "_")
    label = replace(label, r"_+" => "_")
    label = strip(label, ['_', '.', '-'])
    isempty(label) && (label = String(fallback))
    length(label) > 48 && (label = String(strip(first(label, 48), ['_', '.', '-'])))
    return String(label)
end

function _workbench_grid_cache_path(family_key::AbstractString,
                                    analysis_type::AbstractString,
                                    system_key::AbstractString,
                                    grid::NamedTuple{(:x_min, :x_max, :x_steps, :y_min, :y_max, :y_steps)})
    grid_dir = _workbench_grid_cache_dir()
    mkpath(grid_dir)
    safe_analysis = _workbench_cache_path_component(analysis_type; fallback="analysis")
    safe_system = _workbench_cache_path_component(system_key; fallback="system")
    layout = "$(grid.x_steps)x$(grid.y_steps)"
    return joinpath(grid_dir, "$(safe_system)_$(safe_analysis)_$(_short_hash(family_key))_$(layout).jld2")
end

function _workbench_sample_cache_path(family_key::AbstractString,
                                      analysis_type::AbstractString,
                                      system_key::AbstractString,
                                      line::NamedTuple{(:param_min, :param_max, :param_steps)})
    sweep_dir = _workbench_sweep_cache_dir()
    mkpath(sweep_dir)
    safe_analysis = _workbench_cache_path_component(analysis_type; fallback="analysis")
    safe_system = _workbench_cache_path_component(system_key; fallback="system")
    layout = "p$(line.param_steps)"
    return joinpath(sweep_dir, "$(safe_system)_$(safe_analysis)_$(_short_hash(family_key))_$(layout).jld2")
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
                                    analysis_type::Union{Nothing, AbstractString}=nothing,
                                    dir::AbstractString=_workbench_grid_cache_dir())
    matches = String[]
    for file_path in _workbench_cache_files(dir)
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
    for file_path in _matching_grid_cache_files(expected_metadata; cache_type="sample", analysis_type=analysis_type, dir=_workbench_sweep_cache_dir())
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
                                      backend::ComputeBackend=CPUBackend(),
                                      log::Union{Nothing, Function}=nothing)
    requested_grid = cache_spec["requestedGrid"]
    a_vals, b_vals = _grid_cache_values(requested_grid)
    na, nb = length(a_vals), length(b_vals)

    if _map_seed_mode(cfg) != :fixed || _map_multistability_enabled(cfg)
        result, map_diag = _bifurcation_map(sys, cfg; initial_point=initial_point, backend=backend)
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

    result, map_diag = _bifurcation_map(sys, cfg; initial_point=initial_point, cells=cells, backend=backend)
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
                                      backend::ComputeBackend=CPUBackend(),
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
            abstol=abstol,
            backend=backend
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
        cells=cells,
        backend=backend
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
                                     backend::ComputeBackend=CPUBackend(),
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

    result = lyapunov_field(sys, cfg; initial_point=initial_point, cells=cells, backend=backend)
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
                                     backend::ComputeBackend=CPUBackend(),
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

    result = lyapunov_field(sys, cfg; initial_point=initial_point, solver=solver, reltol=reltol, abstol=abstol, cells=cells, backend=backend)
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
                             backend::ComputeBackend=CPUBackend(),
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

    result = basins_of_attraction(sys, cfg; cells=cells, backend=backend)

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
                             backend::ComputeBackend=CPUBackend(),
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

    result = basins_of_attraction(sys, cfg; solver=solver, reltol=reltol, abstol=abstol, cells=cells, backend=backend)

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

