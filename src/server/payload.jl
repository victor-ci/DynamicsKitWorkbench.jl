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
                                         abstol::Float64=1e-8,
                                         attach_numerics::Bool=true)
    merged = Dict{String, Any}(String(k) => v for (k, v) in pairs(metadata))
    merged["period"] = branch.period
    merged["source"] = source
    merged["parentBranchId"] = parent_branch_id
    merged["snapshotId"] = snapshot_id
    merged["generation"] = generation
    diagnostics = _jsonish_dict(get(merged, "diagnostics", _branch_diagnostics(branch, config)))
    attach_numerics && _attach_branch_numerics!(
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
    points = _branch_points(branch)
    if any(pt -> !hasproperty(pt, :stable), points)
        throw(ArgumentError("Branch points do not include stored stability flags."))
    end
    return [Bool(getproperty(pt, :stable)) for pt in points]
end

function _maybe_stored_branch_stability_flags(branch::BranchResult, expected_count::Int)
    flags = try
        _stored_branch_stability_flags(branch)
    catch err
        err isa ArgumentError || rethrow()
        return nothing
    end
    return length(flags) == expected_count ? flags : nothing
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
                         x_override::Union{Nothing, Vector{Float64}}=nothing,
                         family_metadata::Union{Nothing, AbstractDict}=nothing)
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
    payload = Dict(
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
    if !isnothing(family_metadata)
        for key in (
            "familyId", "familyIndex", "familyLabel", "familyConfidence",
            "basinId", "basinIndex", "basinLabel", "basinObserved", "basinConfidence"
        )
            haskey(family_metadata, key) && (payload[key] = family_metadata[key])
        end
    end
    return payload
end

function _branch_summary(session::WorkbenchSession, entry::WorkbenchBranchEntry; family_metadata::Union{Nothing, AbstractDict}=nothing)
    traces = _session_branch_phase_payloads_cached(session, entry)
    stability_flags = isempty(traces) ? Bool[] : collect(Bool, traces[1].stable)
    params_override = isempty(traces) ? Float64[] : collect(Float64, traces[1].params)
    x_override = isempty(traces) ? Float64[] : collect(Float64, traces[1].states[1])
    return _branch_summary(entry, stability_flags; params_override=params_override, x_override=x_override, family_metadata=family_metadata)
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

_matrix_row_payload(mat::AbstractMatrix) = [collect(row) for row in eachrow(mat)]

# Special-float-preserving row payload: distances/margins carry meaning in their non-finite values
# (Inf = no boundary along the grid line, NaN = invalid/unknown cell), which `_json_safe` would flatten
# to a single `null`. Encode each cell as a finite number or one of the string tokens the frontend
# decodes ("inf"/"-inf"/"nan"), matching the library's own special-float wire encoding.
_encode_special_cell(v::Real) = isfinite(v) ? Float64(v) : (isnan(v) ? "nan" : (v > 0 ? "inf" : "-inf"))
_special_float_row_payload(mat::AbstractMatrix) = [Any[_encode_special_cell(v) for v in row] for row in eachrow(mat)]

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

function _map_adaptive_summary_payload(summary_diag::AbstractDict)
    # Converts the adaptiveSummary dict from _run_adaptive_bifurcation_map diagnostics
    # into a concise status-strip-friendly form.
    Dict{String, Any}(
        "budgetUsed"       => _as_int(get(summary_diag, "budgetUsed", 0), 0),
        "totalBudget"      => _as_int(get(summary_diag, "totalBudget", 0), 0),
        "coarseEvals"      => _as_int(get(summary_diag, "coarseEvaluations", 0), 0),
        "refinementEvals"  => _as_int(get(summary_diag, "refinementEvals", 0), 0),
        "budgetExhausted"  => _as_bool(get(summary_diag, "budgetExhausted", false), false),
        "uninspectedCells" => _as_int(get(summary_diag, "uninspectedCells", 0), 0),
        "maxDepthReached"  => _as_int(get(summary_diag, "maxDepthReached", 0), 0),
        "maxDepthAllowed"  => _as_int(get(summary_diag, "maxDepthAllowed", 0), 0),
        "leafCells"        => _as_int(get(summary_diag, "leafCells", 0), 0),
        "boundarySegments" => _as_int(get(summary_diag, "boundarySegments", 0), 0)
    )
end

const _ADAPTIVE_RASTER_MAX_DIM = 1024
const _ADAPTIVE_RASTER_MIN_DIM = 32
const _ADAPTIVE_BOUNDARY_CAP = 20_000

function _leaf_classification(cell::AdaptiveMapLeafCell, samples::AbstractVector)::Tuple{Int, Int}
    if cell.si_center > 0
        s = samples[cell.si_center]
        return (s.status_code, s.period)
    end
    corners = (samples[cell.si_sw], samples[cell.si_se], samples[cell.si_nw], samples[cell.si_ne])
    counts = Dict{Tuple{Int, Int}, Int}()
    for s in corners
        key = (s.status_code, s.period)
        counts[key] = get(counts, key, 0) + 1
    end
    max_count = maximum(values(counts))
    winners = sort!([key for (key, count) in counts if count == max_count])
    return length(winners) == 1 ? only(winners) : (0, 0)
end

function _adaptive_category_label(sc::Int, period::Int)::String
    if sc == 1 && period > 0
        return "Period $(period)"
    elseif sc == 0
        return "Unknown / unresolved"
    elseif sc == 2
        return "Aperiodic / high-period"
    elseif sc == 3
        return "Diverged"
    elseif sc == 4
        return "Insufficient crossings"
    elseif sc == 5
        return "Integration failed"
    elseif sc == 6
        return "Invalid state"
    else
        return replace(_map_status_label(sc), '_' => ' ')
    end
end

function _adaptive_status_category(sc::Int, period::Int)::String
    if sc == 1 && period > 0
        return "periodic"
    elseif sc == 0
        return "unknown"
    elseif sc == 2
        return "aperiodic"
    elseif sc == 3
        return "diverged"
    elseif sc == 4
        return "insufficient_crossings"
    elseif sc == 5
        return "integration_failed"
    elseif sc == 6
        return "invalid_state"
    else
        return "unknown"
    end
end

function _build_category_table(classifications::AbstractVector{Tuple{Int, Int}})
    unique_keys = sort!(unique(classifications))
    table = Dict{Tuple{Int, Int}, Int}()
    rows = Dict{String, Any}[]
    if (0, 0) in unique_keys
        table[(0, 0)] = 0
        push!(rows, Dict{String, Any}(
            "code" => 0,
            "statusCode" => 0,
            "period" => 0,
            "label" => "Unknown / unresolved",
            "statusCategory" => "unknown",
        ))
    end
    code = 1
    for (sc, period) in unique_keys
        sc == 0 && period == 0 && continue
        table[(sc, period)] = code
        push!(rows, Dict{String, Any}(
            "code" => code,
            "statusCode" => sc,
            "period" => period,
            "label" => _adaptive_category_label(sc, period),
            "statusCategory" => _adaptive_status_category(sc, period),
        ))
        code += 1
    end
    return table, rows
end

function _adaptive_raster_pixel_range(lo::Int, hi::Int, lattice_extent::Int, pixels::Int)
    first_pixel = clamp(ceil(Int, lo * pixels / lattice_extent + 0.5), 1, pixels)
    last_pixel = clamp(ceil(Int, hi * pixels / lattice_extent + 0.5) - 1, 0, pixels)
    return first_pixel:last_pixel
end

function _adaptive_raster_payload(result::AdaptiveMapResult;
                                  max_width::Int=_ADAPTIVE_RASTER_MAX_DIM,
                                  max_height::Int=_ADAPTIVE_RASTER_MAX_DIM)
    isempty(result.leaf_cells) && throw(ArgumentError(
        "adaptive map result has no leaf cells to render"))
    lat_w = maximum(cell.ia1 for cell in result.leaf_cells)
    lat_h = maximum(cell.ib1 for cell in result.leaf_cells)
    lat_w > 0 && lat_h > 0 || throw(ArgumentError(
        "adaptive map result has invalid leaf-cell lattice dimensions"))

    max_width >= _ADAPTIVE_RASTER_MIN_DIM || throw(ArgumentError(
        "Adaptive raster width must be at least $(_ADAPTIVE_RASTER_MIN_DIM)."))
    max_height >= _ADAPTIVE_RASTER_MIN_DIM || throw(ArgumentError(
        "Adaptive raster height must be at least $(_ADAPTIVE_RASTER_MIN_DIM)."))
    rw = clamp(lat_w, _ADAPTIVE_RASTER_MIN_DIM, max_width)
    rh = clamp(lat_h, _ADAPTIVE_RASTER_MIN_DIM, max_height)
    aggregated = rw < lat_w || rh < lat_h

    n_cells = length(result.leaf_cells)
    cell_class = Vector{Tuple{Int, Int}}(undef, n_cells)
    for (i, cell) in enumerate(result.leaf_cells)
        cell_class[i] = _leaf_classification(cell, result.samples)
    end

    cat_table, cat_rows = _build_category_table(cell_class)
    z = zeros(Int, rh, rw)
    for (cidx, cell) in enumerate(result.leaf_cells)
        px = _adaptive_raster_pixel_range(cell.ia0, cell.ia1, lat_w, rw)
        py = _adaptive_raster_pixel_range(cell.ib0, cell.ib1, lat_h, rh)
        isempty(px) || isempty(py) || (z[py, px] .= get(cat_table, cell_class[cidx], 0))
    end

    coarse = result.coarse_result
    a_min, a_max = coarse.a_grid[1], coarse.a_grid[end]
    b_min, b_max = coarse.b_grid[1], coarse.b_grid[end]
    x_coords = [a_min + (px - 0.5) * (a_max - a_min) / rw for px in 1:rw]
    y_coords = [b_min + (py - 0.5) * (b_max - b_min) / rh for py in 1:rh]

    return Dict{String, Any}(
        "z" => _matrix_row_payload(z),
        "x" => x_coords,
        "y" => y_coords,
        "categoryTable" => cat_rows,
        "lodMeta" => Dict{String, Any}(
            "rasterW" => rw,
            "rasterH" => rh,
            "originalLeafCount" => n_cells,
            "maxDepthReached" => result.max_depth_reached,
            "maxDepthAllowed" => result.max_depth_allowed,
            "latticeW" => lat_w,
            "latticeH" => lat_h,
            "aggregated" => aggregated,
            "storedResultStatus" => "complete",
        ),
    )
end

function _adaptive_boundary_sample(segments::AbstractVector, requested_limit::Int=_ADAPTIVE_BOUNDARY_CAP)
    n = length(segments)
    n == 0 && return (Int[], String[])
    # Clamp requested_limit: values >= full count return every segment exactly.
    limit = requested_limit >= n ? n : max(1, requested_limit)
    group_keys = Dict{Tuple{Tuple{Int, Int}, Tuple{Int, Int}, Symbol}, Vector{Int}}()
    for (i, seg) in enumerate(segments)
        gk = (seg.key_a, seg.key_b, seg.ambiguity)
        push!(get!(group_keys, gk, Int[]), i)
    end
    n <= limit && return (collect(1:n), String[])

    selected = Int[]
    for idxs in values(group_keys)
        push!(selected, idxs[1])
    end
    remaining = limit - length(selected)
    if remaining > 0
        ordered_groups = sort!(collect(values(group_keys)); by=first)
        for idxs in ordered_groups
            length(idxs) <= 1 && continue
            extra = min(length(idxs) - 1, max(1, round(Int, remaining * (length(idxs) - 1) / max(n - length(group_keys), 1))))
            if extra > 0
                step = max(1, fld(length(idxs) - 1, extra))
                count = 0
                for j in 2:step:length(idxs)
                    push!(selected, idxs[j])
                    count += 1
                    (count >= extra || length(selected) >= limit) && break
                end
            end
            length(selected) >= limit && break
        end
    end
    sort!(unique!(selected))
    if length(selected) > limit
        resize!(selected, limit)
    end
    return (selected, String[])
end

function _adaptive_heatmap_plot_payload(session::WorkbenchSession;
                                         boundary_limit::Int=_ADAPTIVE_BOUNDARY_CAP,
                                         raster_width::Int=_ADAPTIVE_RASTER_MAX_DIM,
                                         raster_height::Int=_ADAPTIVE_RASTER_MAX_DIM)
    result = session.data["adaptive_map"]::AdaptiveMapResult
    coarse = result.coarse_result
    raster = _adaptive_raster_payload(
        result; max_width=raster_width, max_height=raster_height)

    segs = result.boundary_segments
    sampled_indices, _ = _adaptive_boundary_sample(segs, boundary_limit)
    n_rendered = length(sampled_indices)
    n_original = length(segs)
    seg_a = Vector{Union{Float64, Nothing}}(undef, n_rendered * 3)
    seg_b = Vector{Union{Float64, Nothing}}(undef, n_rendered * 3)
    seg_ambiguity = Vector{String}(undef, n_rendered)
    seg_ka_code = Vector{Int}(undef, n_rendered)
    seg_ka_period = Vector{Int}(undef, n_rendered)
    seg_kb_code = Vector{Int}(undef, n_rendered)
    seg_kb_period = Vector{Int}(undef, n_rendered)
    for (out_i, seg_i) in enumerate(sampled_indices)
        seg = segs[seg_i]
        base_i = (out_i - 1) * 3 + 1
        seg_a[base_i] = seg.a0
        seg_a[base_i + 1] = seg.a1
        seg_a[base_i + 2] = nothing
        seg_b[base_i] = seg.b0
        seg_b[base_i + 1] = seg.b1
        seg_b[base_i + 2] = nothing
        seg_ambiguity[out_i] = String(seg.ambiguity)
        seg_ka_code[out_i] = seg.key_a[1]
        seg_ka_period[out_i] = seg.key_a[2]
        seg_kb_code[out_i] = seg.key_b[1]
        seg_kb_period[out_i] = seg.key_b[2]
    end

    diagnostics = get(session.data, "diagnostics", Dict{String, Any}())
    adaptive_diag = diagnostics isa AbstractDict ? get(diagnostics, "adaptiveSummary", nothing) : nothing
    summary_payload = adaptive_diag isa AbstractDict ? _map_adaptive_summary_payload(adaptive_diag) : Dict{String, Any}()

    payload = Dict{String, Any}(
        "kind" => "adaptiveHeatmap",
        "layout" => _plot_layout_payload(session),
        "maxPeriod" => coarse.max_period,
        "computeBackend" => String(result.compute_backend),
        "statusLabels" => Dict(string(code) => _map_status_label(code) for code in 0:6),
        "boundarySegments" => Dict{String, Any}(
            "a" => seg_a,
            "b" => seg_b,
            "ambiguity" => seg_ambiguity,
            "kaCode" => seg_ka_code,
            "kaPeriod" => seg_ka_period,
            "kbCode" => seg_kb_code,
            "kbPeriod" => seg_kb_period,
            "renderedCount" => n_rendered,
            "originalCount" => n_original,
            "capApplied" => n_rendered < n_original,
        ),
        "raster" => raster,
        "summary" => summary_payload,
    )
    return payload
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

function _brute_force_cloud_manifest(result::BruteForceResult)
    labels = _state_axis_labels(size(result.points, 2))
    Dict{String, Any}(
        "lazy" => true,
        "revision" => string(result.timestamp),
        "totalCount" => length(result.params),
        "availableProperties" => ["param", labels..., "pointIndex"],
        "stateLabels" => labels,
        "x" => Float64[],
        "y" => Float64[],
        "pointData" => Dict{String, Any}(),
    )
end

function _brute_force_property(result::BruteForceResult, property::AbstractString)
    key = String(property)
    key == "param" && return result.params
    key == "pointIndex" && return Base.OneTo(length(result.params))
    match_result = match(r"^x([1-9][0-9]*)$", key)
    isnothing(match_result) && throw(ArgumentError(
        "Cloud property '$key' is unavailable. Choose param, pointIndex, or a state coordinate."))
    index = parse(Int, only(match_result.captures))
    1 <= index <= size(result.points, 2) || throw(ArgumentError(
        "Cloud property '$key' is unavailable for this $(size(result.points, 2))-dimensional result."))
    return @view result.points[:, index]
end

function _cloud_query_bound(query::AbstractDict, key::String)
    raw = get(query, key, nothing)
    (isnothing(raw) || isempty(String(raw))) && return nothing
    value = tryparse(Float64, String(raw))
    (isnothing(value) || !isfinite(value)) && throw(ArgumentError(
        "$key must be a finite number."))
    return value
end

function _cloud_sample_indices(
    x_values::AbstractVector,
    y_values::AbstractVector,
    target::Int;
    x_min::Union{Nothing, Float64}=nothing,
    x_max::Union{Nothing, Float64}=nothing,
    y_min::Union{Nothing, Float64}=nothing,
    y_max::Union{Nothing, Float64}=nothing,
)
    n = min(length(x_values), length(y_values))
    finite_indices = Int[
        index for index in 1:n
        if isfinite(Float64(x_values[index])) && isfinite(Float64(y_values[index]))
    ]
    isempty(finite_indices) && return Int[], 0

    data_x_min, data_x_max = extrema(Float64(x_values[index]) for index in finite_indices)
    data_y_min, data_y_max = extrema(Float64(y_values[index]) for index in finite_indices)
    x_lo = isnothing(x_min) ? data_x_min : min(x_min, something(x_max, x_min))
    x_hi = isnothing(x_max) ? data_x_max : max(x_max, something(x_min, x_max))
    y_lo = isnothing(y_min) ? data_y_min : min(y_min, something(y_max, y_min))
    y_hi = isnothing(y_max) ? data_y_max : max(y_max, something(y_min, y_max))

    in_window = Int[
        index for index in finite_indices
        if x_lo <= Float64(x_values[index]) <= x_hi &&
           y_lo <= Float64(y_values[index]) <= y_hi
    ]
    window_total = length(in_window)
    window_total <= target && return in_window, window_total

    budget = min(target, window_total)
    grid_size = max(1, floor(Int, sqrt(budget)))
    dx = x_hi - x_lo
    dy = y_hi - y_lo
    dx == 0 && (dx = 1.0)
    dy == 0 && (dy = 1.0)
    seen_cells = Set{Int}()
    picked = falses(n)
    selected = Int[]
    sizehint!(selected, budget)

    for index in in_window
        cell_x = clamp(floor(Int, ((Float64(x_values[index]) - x_lo) / dx) * grid_size), 0, grid_size - 1)
        cell_y = clamp(floor(Int, ((Float64(y_values[index]) - y_lo) / dy) * grid_size), 0, grid_size - 1)
        cell = cell_x * grid_size + cell_y
        cell in seen_cells && continue
        push!(seen_cells, cell)
        picked[index] = true
        push!(selected, index)
    end

    if length(selected) < budget
        needed = budget - length(selected)
        remaining = window_total - length(selected)
        stride = max(1, fld(remaining, needed))
        non_picked = 0
        added = 0
        for index in in_window
            picked[index] && continue
            if non_picked % stride == 0
                push!(selected, index)
                added += 1
                added >= needed && break
            end
            non_picked += 1
        end
    end
    return selected, window_total
end

function _workbench_cloud_payload(session::WorkbenchSession, query::AbstractDict)
    result = if session.analysis_type == "atlas"
        session.data["brute_force"]
    elseif session.analysis_type == "brute_force"
        session.data["brute_force"]
    else
        throw(ArgumentError(
            "Viewport cloud data is available only for atlas and brute-force sessions."))
    end
    result isa BruteForceResult || error("The session is missing its brute-force cloud result.")

    x_property = _as_string(get(query, "x", "param"), "param")
    y_property = _as_string(get(query, "y", "x1"), "x1")
    x_values = _brute_force_property(result, x_property)
    y_values = _brute_force_property(result, y_property)
    target_raw = tryparse(Int, String(get(query, "target", "50000")))
    isnothing(target_raw) && throw(ArgumentError("target must be a whole number."))
    1_000 <= target_raw <= 600_000 || throw(ArgumentError(
        "target must be between 1000 and 600000."))

    indices, window_total = _cloud_sample_indices(
        x_values,
        y_values,
        target_raw;
        x_min=_cloud_query_bound(query, "xmin"),
        x_max=_cloud_query_bound(query, "xmax"),
        y_min=_cloud_query_bound(query, "ymin"),
        y_max=_cloud_query_bound(query, "ymax"),
    )
    point_indices = copy(indices)
    sampled_x = Float64[Float64(x_values[index]) for index in indices]
    sampled_y = Float64[Float64(y_values[index]) for index in indices]
    point_data = Dict{String, Any}("pointIndex" => point_indices)
    return Dict{String, Any}(
        "revision" => string(result.timestamp),
        "xProperty" => x_property,
        "yProperty" => y_property,
        "x" => sampled_x,
        "y" => sampled_y,
        "pointData" => point_data,
        "sampleCount" => length(indices),
        "windowTotal" => window_total,
        "totalCount" => length(result.params),
    )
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
    stored_flags = _maybe_stored_branch_stability_flags(br, length(branch_points))
    stab = if !isnothing(stability_flags) && length(stability_flags) == length(branch_points)
        stability_flags
    elseif !isnothing(stored_flags)
        stored_flags
    else
        _session_branch_stability_flags(session, br)
    end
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

# Tuned for payload-time branch metadata: enough samples to distinguish families
# without making session load/refresh pay for dense branch re-integration.
const _BRANCH_METADATA_SAMPLE_COUNT = 9
const _BRANCH_METADATA_MIN_CROSSING_TIME = 1e-6
const _BRANCH_METADATA_UI_KEY = "branchMetadata"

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
                              phase::Int,
                              family_metadata::Union{Nothing, AbstractDict}=nothing)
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

    family_props = isnothing(family_metadata) ? String[] : String["familyId", "familyIndex", "familyLabel", "familyConfidence"]
    if !isnothing(family_metadata) && haskey(family_metadata, "basinId")
        append!(family_props, ["basinId", "basinIndex", "basinLabel", "basinObserved", "basinConfidence"])
    end
    available_props = ["param", raw_trace.labels..., "period", "phase", "regime", "stabilityCode", "pointIndex", family_props...]
    run_payloads = Dict{String, Any}[]
    sizehint!(run_payloads, length(pieces))
    for (stability, selected, decimated, original_count) in pieces
        remapped = Int[position_of[idx] for idx in selected]
        item = Dict{String, Any}(
            "branchId" => entry.id,
            "period" => period,
            "regime" => regime,
            "phase" => phase,
            "stability" => stability,
            "source" => entry.source,
            "columnRef" => column_ref,
            "columnIndices" => remapped,
            "availableProperties" => available_props,
            "decimated" => decimated,
            "pointCount" => length(remapped),
            "originalPointCount" => original_count
        )
        if !isnothing(family_metadata)
            for key in (
                "familyId", "familyIndex", "familyLabel", "familyConfidence",
                "basinId", "basinIndex", "basinLabel", "basinObserved", "basinConfidence"
            )
                haskey(family_metadata, key) && (item[key] = family_metadata[key])
            end
        end
        push!(run_payloads, item)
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
    point_count = length(_branch_points(br))
    stored_stability = _maybe_stored_branch_stability_flags(br, point_count)
    recompute_stability = isnothing(stored_stability)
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
            min_crossing_time=1e-6,
            recompute_stability=recompute_stability
        )
    end
    return _branch_plot_traces(session.system, br; orbital=1, params=session.base_params,
        linked_param_indices=_session_linked_param_indices(session, br), recompute_stability=recompute_stability)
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
    canonical_atlas_branch =
        _as_bool(get(entry.metadata, "atlasCanonicalTrim", false), false) &&
        !startswith(entry.source, "preview")
    display_branch = canonical_atlas_branch ? entry.branch : try
        trimmed = _trim_entry_to_period(session, entry.branch)
        isnothing(trimmed) ? entry.branch : trimmed
    catch
        entry.branch
    end
    point_count = length(_branch_points(display_branch))
    stored_stability = _metadata_branch_stability_flags(entry.metadata, point_count)
    isnothing(stored_stability) && (stored_stability = _maybe_stored_branch_stability_flags(display_branch, point_count))
    result = _session_branch_phase_payloads(
        session,
        display_branch;
        stability_flags=stored_stability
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

function _snapshot_branch_metadata_fingerprint(snapshot::WorkbenchSnapshot)
    io = IOBuffer()
    for entry in snapshot.branches
        print(io, entry.id, '\0', entry.branch.period, '\0', entry.source, '\n')
    end
    return bytes2hex(sha1(take!(io)))
end

function _branch_metadata_store!(session::WorkbenchSession)
    existing = get(session.ui_state, _BRANCH_METADATA_UI_KEY, nothing)
    if existing isa AbstractDict
        store = _jsonish_dict(existing)
        session.ui_state[_BRANCH_METADATA_UI_KEY] = store
        return store
    end
    store = Dict{String, Any}()
    session.ui_state[_BRANCH_METADATA_UI_KEY] = store
    return store
end

function _snapshot_cached_branch_metadata(session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    store = get(session.ui_state, _BRANCH_METADATA_UI_KEY, Dict{String, Any}())
    store isa AbstractDict || return Dict{String, Dict{String, Any}}()
    raw = get(store, snapshot.id, nothing)
    raw isa AbstractDict || return Dict{String, Dict{String, Any}}()
    cached = _jsonish_dict(raw)
    get(cached, "fingerprint", "") == _snapshot_branch_metadata_fingerprint(snapshot) || return Dict{String, Dict{String, Any}}()
    entries = get(cached, "entries", Dict{String, Any}())
    entries isa AbstractDict || return Dict{String, Dict{String, Any}}()
    return Dict{String, Dict{String, Any}}(
        String(branch_id) => _jsonish_dict(metadata)
        for (branch_id, metadata) in pairs(entries)
    )
end

function _store_snapshot_branch_metadata!(session::WorkbenchSession, snapshot::WorkbenchSnapshot, metadata::AbstractDict)
    store = _branch_metadata_store!(session)
    store[snapshot.id] = Dict{String, Any}(
        "fingerprint" => _snapshot_branch_metadata_fingerprint(snapshot),
        "entries" => _plain(metadata),
        "createdAt" => string(now())
    )
    return metadata
end

function _clear_branch_metadata!(session::WorkbenchSession)
    pop!(session.ui_state, _BRANCH_METADATA_UI_KEY, nothing)
    return nothing
end

function _compute_snapshot_branch_metadata(session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    isempty(snapshot.branches) && return Dict{String, Dict{String, Any}}()
    linked = _session_linked_param_indices(session, first(snapshot.branches).branch)
    assignments = _branch_family_assignments(
        session.system,
        BranchResult[entry.branch for entry in snapshot.branches];
        params=session.base_params,
        linked_param_indices=linked,
        sample_count=_BRANCH_METADATA_SAMPLE_COUNT,
        solver=session.system isa ContinuousODE ? _session_solver(session) : nothing,
        reltol=_session_reltol(session),
        abstol=_session_abstol(session),
        min_crossing_time=_BRANCH_METADATA_MIN_CROSSING_TIME
    )
    isnothing(assignments) && return Dict{String, Dict{String, Any}}()

    family_by_entry = Dict{String, Dict{String, Any}}()
    for assignment in assignments
        idx = getproperty(assignment, :branch_index)
        1 <= idx <= length(snapshot.branches) || continue
        entry = snapshot.branches[idx]
        family_by_entry[entry.id] = Dict{String, Any}(
            "familyId" => String(getproperty(assignment, :family_id)),
            "familyIndex" => Int(getproperty(assignment, :family_index)),
            "familyLabel" => String(getproperty(assignment, :family_label)),
            "familyConfidence" => Float64(getproperty(assignment, :confidence)),
            "familyDiagnostics" => _plain(getproperty(assignment, :diagnostics))
        )
    end
    if haskey(session.data, "brute_force")
        basin_assignments = _branch_basin_assignments(
            session.system,
            BranchResult[entry.branch for entry in snapshot.branches],
            session.data["brute_force"];
            params=session.base_params,
            linked_param_indices=linked,
            sample_count=_BRANCH_METADATA_SAMPLE_COUNT,
            solver=session.system isa ContinuousODE ? _session_solver(session) : nothing,
            reltol=_session_reltol(session),
            abstol=_session_abstol(session),
            min_crossing_time=_BRANCH_METADATA_MIN_CROSSING_TIME
        )
        if !isnothing(basin_assignments)
            seed_label = _as_string(get(session.run_config, "initialPoint", ""), "")
            isempty(strip(seed_label)) && (seed_label = "default seed")
            for assignment in basin_assignments
                idx = getproperty(assignment, :branch_index)
                1 <= idx <= length(snapshot.branches) || continue
                entry = snapshot.branches[idx]
                metadata = get!(family_by_entry, entry.id) do
                    Dict{String, Any}()
                end
                observed = Bool(getproperty(assignment, :observed))
                metadata["basinId"] = observed ? "seed:$(seed_label)" : "unobserved"
                metadata["basinIndex"] = observed ? 1 : 0
                metadata["basinLabel"] = observed ? "Seed basin ($(seed_label))" : "Not reached by seed"
                metadata["basinObserved"] = observed
                metadata["basinConfidence"] = Float64(getproperty(assignment, :confidence))
                metadata["basinDiagnostics"] = _plain(getproperty(assignment, :diagnostics))
            end
        end
    end
    return family_by_entry
end

function _resolve_snapshot_branch_metadata!(session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    metadata = _compute_snapshot_branch_metadata(session, snapshot)
    _store_snapshot_branch_metadata!(session, snapshot, metadata)
    return metadata
end

# Historical internal name kept for diagnostics/scripts. It computes fresh
# metadata; normal payload shaping uses `_snapshot_cached_branch_metadata`.
_snapshot_family_metadata(session::WorkbenchSession, snapshot::WorkbenchSnapshot) =
    _compute_snapshot_branch_metadata(session, snapshot)

function _snapshot_trace_payload(session::WorkbenchSession,
                                 snapshot::WorkbenchSnapshot,
                                 family_metadata::AbstractDict=Dict{String, Dict{String, Any}}();
                                 for_export::Bool=false)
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
    max_trace_points = for_export ? 0 : _session_plot_max_trace_points(session)
    branch_traces = Vector{Any}(undef, length(snapshot.branches))
    if session.system isa ContinuousODE && Threads.nthreads() > 1 && length(snapshot.branches) > 1
        @sync for (index, entry) in enumerate(snapshot.branches)
            Threads.@spawn branch_traces[index] =
                _session_branch_phase_payloads_cached(session, entry)
        end
    else
        for (index, entry) in enumerate(snapshot.branches)
            branch_traces[index] = _session_branch_phase_payloads_cached(session, entry)
        end
    end

    for (entry_index, entry) in enumerate(snapshot.branches)
        br = entry.branch
        family = get(family_metadata, entry.id, nothing)
        period_counters[br.period] = get(period_counters, br.period, 0) + 1
        regime = period_counters[br.period]
        traces = branch_traces[entry_index]
        for (phase, trace) in enumerate(traces)
            column_ref, sliced_column, run_payloads = _trace_phase_payload(
                trace, entry;
                gap_threshold=gap_threshold,
                max_points=max_trace_points,
                period=br.period,
                regime=regime,
                phase=phase,
                family_metadata=family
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

function _snapshot_metadata_payload(session::WorkbenchSession, snapshot::WorkbenchSnapshot; family_metadata::Union{Nothing, AbstractDict}=nothing)
    family_metadata = isnothing(family_metadata) ? _snapshot_cached_branch_metadata(session, snapshot) : family_metadata
    Dict{String, Any}(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => string(snapshot.created_at),
        "branches" => [_branch_summary(session, entry; family_metadata=get(family_metadata, entry.id, nothing)) for entry in snapshot.branches],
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

function _matching_special_point_index(points::Vector{Dict{String, Any}},
                                       item::AbstractDict{<:AbstractString, <:Any};
                                       param_tol::Float64=1e-6)
    item_type = lowercase(_as_string(get(item, "type", ""), ""))
    item_branch_id = _as_string(get(item, "branchId", ""), "")
    item_param = _as_float(get(item, "param", Inf), Inf)
    return findfirst(points) do existing
        lowercase(_as_string(get(existing, "type", ""), "")) == item_type || return false
        _as_string(get(existing, "branchId", ""), "") == item_branch_id || return false
        abs(_as_float(get(existing, "param", Inf), Inf) - item_param) <= param_tol || return false
        item_type == "ns" || return true
        existing_multiplier = get(existing, "criticalMultiplier", nothing)
        candidate_multiplier = get(item, "criticalMultiplier", nothing)
        existing_multiplier isa AbstractVector || return false
        candidate_multiplier isa AbstractVector || return false
        length(existing_multiplier) == 2 && length(candidate_multiplier) == 2 || return false
        return hypot(
            _as_float(existing_multiplier[1], Inf) - _as_float(candidate_multiplier[1], Inf),
            _as_float(existing_multiplier[2], Inf) - _as_float(candidate_multiplier[2], Inf),
        ) <= 1e-6
    end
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
            duplicate_index = _matching_special_point_index(points, item)
            if isnothing(duplicate_index)
                push!(points, item)
            else
                merge!(points[duplicate_index], item)
            end
        end
    end
    _append_map_special_points!(points, session, snapshot)
    _append_border_collision_points!(points, session, snapshot)
    return points
end

# Overlay map fold/flip/NS points as additional special-point markers, keyed by
# branch identity so atlas refinement cannot misassign annotations.
function _append_map_special_points!(points::Vector{Dict{String, Any}}, session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    map_sets = get(session.data, "map_special_points", nothing)
    map_sets isa AbstractDict || return points
    for entry in snapshot.branches
        located = get(map_sets, entry.id, nothing)
        (located === nothing || isempty(located)) && continue
        traces = _session_branch_phase_payloads_cached(session, entry)
        isempty(traces) && continue
        raw = traces[1]
        np = length(raw.params)
        np == 0 && continue
        sorted_params, sorted_order = _sorted_param_lookup(raw.params)
        for sp in located
            sp_type = lowercase(_as_string(get(sp, "type", ""), ""))
            sp_type in ("pd", "fold", "ns") || continue
            sp_param = _as_float(get(sp, "param", NaN), NaN)
            isfinite(sp_param) || continue
            best = _nearest_sorted_param_index(sorted_params, sorted_order, sp_param)
            item = Dict{String, Any}(
                "type" => sp_type,
                "param" => sp_param,
                "period" => entry.branch.period,
                "branchId" => entry.id,
                "pointIndex" => best,
                "source" => "map",
                "converged" => _as_bool(get(sp, "converged", true), true),
            )
            normal_form = get(sp, "normalForm", nothing)
            normal_form isa AbstractDict &&
                (item["normalForm"] = _plain(normal_form))
            critical_multiplier = get(sp, "criticalMultiplier", nothing)
            critical_multiplier isa AbstractVector &&
                (item["criticalMultiplier"] = _plain(critical_multiplier))
            for (label, values) in zip(raw.labels, raw.states)
                item[label] = Float64(values[best])
            end
            duplicate_index = _matching_special_point_index(points, item)
            if isnothing(duplicate_index)
                push!(points, item)
            else
                merge!(points[duplicate_index], item)
            end
        end
    end
    return points
end

# Curated scalar view of a serialized `BorderCollisionClassification`. The library's wire dict also
# carries Jacobians, spectra and raw invariants; the browser only needs the interpreted scalars for
# hover/table, so heavy matrices and eigenvalue lists are intentionally dropped to keep the payload
# lean. Non-`:ok` statuses (`:unavailable`, `:degenerate`, `:noncontinuous`, …) are preserved
# verbatim so the frontend can report them honestly rather than fabricate a scenario.
function _border_collision_classification_view(classification)
    classification isa AbstractDict || return nothing
    view = Dict{String, Any}(
        "scenario" => _as_string(get(classification, "scenario", "undetermined"), "undetermined"),
        "status" => _as_string(get(classification, "status", "unavailable"), "unavailable"),
        "inference" => _as_string(get(classification, "inference", ""), ""),
        "convention" => _as_string(get(classification, "convention", ""), ""),
    )
    haskey(classification, "period") && (view["period"] = _as_int(get(classification, "period", 0), 0))
    for key in ("generic", "transversal", "continuous",
                "companionExists", "companionAdmissible", "companionStable",
                "stableL", "stableR")
        val = get(classification, key, nothing)
        val isa Bool && (view[key] = val)
    end
    for key in ("persistenceSign", "companionSign")
        haskey(classification, key) && (view[key] = _as_int(get(classification, key, 0), 0))
    end
    for key in ("spectralRadiusL", "spectralRadiusR", "companionSpectralRadius",
                "transversalityMeasure", "continuityResidual")
        haskey(classification, key) || continue
        val = _as_float(get(classification, key, NaN), NaN)
        isfinite(val) && (view[key] = val)
    end
    warnings = get(classification, "warnings", nothing)
    warnings isa AbstractVector &&
        (view["warnings"] = String[_as_string(w, "") for w in warnings])
    return view
end

_border_prediction_plain(value::Nothing) = nothing
_border_prediction_plain(value::Bool) = value
_border_prediction_plain(value::Real) = isfinite(Float64(value)) ? Float64(value) : nothing
_border_prediction_plain(value::AbstractString) = String(value)
_border_prediction_plain(value::Symbol) = String(value)
_border_prediction_plain(value::AbstractDict) =
    Dict{String, Any}(_as_string(k, "") => _border_prediction_plain(v) for (k, v) in value)
_border_prediction_plain(value::AbstractVector) = [_border_prediction_plain(v) for v in value]
_border_prediction_plain(value) = _as_string(value, "")

function _border_scenario_prediction_view(prediction)
    prediction isa AbstractDict || return nothing
    view = Dict{String, Any}(
        "status" => _as_string(get(prediction, "status", "refused"), "refused"),
        "model" => _as_string(get(prediction, "model", "unsupported"), "unsupported"),
        "predictedCascade" => _as_string(get(prediction, "predictedCascade", "undetermined"), "undetermined"),
        "robustChaosVerdict" => _as_string(get(prediction, "robustChaosVerdict", "not_applicable"), "not_applicable"),
        "inference" => _as_string(get(prediction, "inference", ""), ""),
        "convention" => _as_string(get(prediction, "convention", ""), ""),
    )
    params = get(prediction, "bcnfParameters", nothing)
    params isa AbstractDict && (view["bcnfParameters"] = Dict{String, Any}(
        _as_string(k, "") => _as_float(v, NaN) for (k, v) in params if isfinite(_as_float(v, NaN))))
    conditions = get(prediction, "robustChaosConditions", nothing)
    conditions isa AbstractDict && (view["robustChaosConditions"] = Dict{String, Any}(
        _as_string(k, "") => _border_prediction_plain(v) for (k, v) in conditions))
    rungs = get(prediction, "periodAddingRungs", nothing)
    if rungs isa AbstractVector
        view["periodAddingRungs"] = [
            Dict{String, Any}(
                "word" => _as_string(get(rung, "word", ""), ""),
                "period" => _as_int(get(rung, "period", 0), 0),
                "rotationNumerator" => _as_int(get(rung, "rotationNumerator", 0), 0),
            )
            for rung in rungs if rung isa AbstractDict
        ]
    end
    warnings = get(prediction, "warnings", nothing)
    warnings isa AbstractVector &&
        (view["warnings"] = String[_as_string(w, "") for w in warnings])
    return view
end

# Overlay border-collision points as additional special-point markers of type `bcb`. Like
# `_append_map_special_points!` these are keyed by branch identity (atlas refinement safe).
# Every returned point — including
# non-`:ok` classifications the library chose to surface — is emitted so the UI never hides an
# `:unavailable`/`:degenerate` verdict.
function _append_border_collision_points!(points::Vector{Dict{String, Any}}, session::WorkbenchSession, snapshot::WorkbenchSnapshot)
    bcb_sets = get(session.data, "border_collision_points", nothing)
    bcb_sets isa AbstractDict || return points
    for entry in snapshot.branches
        located = get(bcb_sets, entry.id, nothing)
        (located === nothing || isempty(located)) && continue
        traces = _session_branch_phase_payloads_cached(session, entry)
        isempty(traces) && continue
        raw = traces[1]
        np = length(raw.params)
        np == 0 && continue
        sorted_params, sorted_order = _sorted_param_lookup(raw.params)
        for pt in located
            pt isa AbstractDict || continue
            classification = _border_collision_classification_view(get(pt, "classification", nothing))
            scenario = isnothing(classification) ? "undetermined" : get(classification, "scenario", "undetermined")
            status = isnothing(classification) ? "unavailable" : get(classification, "status", "unavailable")
            sp_param = _as_float(get(pt, "param", NaN), NaN)
            # An `:unavailable`/`:degenerate` point can carry a non-finite locating parameter; anchor
            # it to the branch start rather than dropping it so the honest verdict still reaches the UI.
            # `parameterLocated` keeps that display anchor from being misreported as a collision location.
            best = isfinite(sp_param) ?
                   _nearest_sorted_param_index(sorted_params, sorted_order, sp_param) : 1
            parameter_located = isfinite(sp_param)
            display_param = parameter_located ? sp_param : Float64(raw.params[best])
            item = Dict{String, Any}(
                "type" => "bcb",
                "param" => display_param,
                "parameterLocated" => parameter_located,
                "period" => _as_int(get(pt, "period", entry.branch.period), entry.branch.period),
                "branchId" => entry.id,
                "pointIndex" => best,
                "source" => "bcb",
                "converged" => _as_bool(get(pt, "converged", false), false),
                "event" => _as_string(get(pt, "eventName", ""), ""),
                "guardComponent" => _as_int(get(pt, "guardComponent", 1), 1),
                "collidingPhase" => _as_int(get(pt, "collidingPhase", 0), 0),
                "scenario" => scenario,
                "status" => status,
            )
            itinerary = get(pt, "itinerary", nothing)
            itinerary isa AbstractVector &&
                (item["itinerary"] = Int[_as_int(v, 0) for v in itinerary])
            isnothing(classification) || (item["classification"] = classification)
            prediction = _border_scenario_prediction_view(get(pt, "scenarioPrediction", nothing))
            isnothing(prediction) || (item["scenarioPrediction"] = prediction)
            orbit = get(pt, "orbit", nothing)
            colliding_phase = item["collidingPhase"]
            colliding_state = if orbit isa AbstractVector &&
                                 1 <= colliding_phase <= length(orbit) &&
                                 orbit[colliding_phase] isa AbstractVector
                orbit[colliding_phase]
            else
                nothing
            end
            for (state_index, (label, values)) in enumerate(zip(raw.labels, raw.states))
                sampled = Float64(values[best])
                refined = colliding_state isa AbstractVector && state_index <= length(colliding_state) ?
                          _as_float(colliding_state[state_index], sampled) : sampled
                item[label] = isfinite(refined) ? refined : sampled
            end
            push!(points, item)
        end
    end
    return points
end

function _snapshot_payload(session::WorkbenchSession,
                           snapshot::WorkbenchSnapshot,
                           family_metadata::Union{Nothing, AbstractDict}=nothing;
                           for_export::Bool=false)
    state_labels = _state_axis_labels(session.system isa ContinuousODE ? state_dim(session.system) : session.system.dim)
    family_metadata = isnothing(family_metadata) ? _snapshot_cached_branch_metadata(session, snapshot) : family_metadata
    traces, trace_columns = _snapshot_trace_payload(
        session, snapshot, family_metadata; for_export=for_export)
    family_props = isempty(family_metadata) ? String[] : String["familyId", "familyIndex", "familyLabel", "familyConfidence"]
    if any(metadata -> haskey(metadata, "basinId"), values(family_metadata))
        append!(family_props, ["basinId", "basinIndex", "basinLabel", "basinObserved", "basinConfidence"])
    end
    Dict(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => string(snapshot.created_at),
        "stateLabels" => state_labels,
        "availableProperties" => ["param", state_labels..., "period", "phase", "regime", "stabilityCode", "pointIndex", family_props...],
        "branches" => [_branch_summary(session, entry; family_metadata=get(family_metadata, entry.id, nothing)) for entry in snapshot.branches],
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
            "title" => "$(session.system_label) — Branch atlas"
        )
    elseif analysis_type == "continuation"
        param_name = isempty(session.system.param_names) ? "param" : _as_string(get(session.run_config, "bifurcationParam", String(first(session.system.param_names))), String(first(session.system.param_names)))
        return Dict(
            "xTitle" => param_name,
            "yTitle" => "x (Poincaré section)",
            "title" => "$(session.system_label) — Continuation"
        )
    elseif analysis_type == "brute_force"
        bf = session.data["brute_force"]
        return Dict(
            "xTitle" => String(bf.param_name),
            "yTitle" => "x₁",
            "title" => "$(session.system_label) — Bifurcation diagram"
        )
    elseif analysis_type == "lyapunov_diagram"
        result = session.data["lyapunov_diagram"]
        return Dict(
            "xTitle" => String(result.param_name),
            "yTitle" => "Largest Lyapunov exponent",
            "title" => "$(session.system_label) — Lyapunov diagram"
        )
    elseif analysis_type == "lyapunov_spectrum"
        result = session.data["lyapunov_spectrum"]
        return Dict(
            "xTitle" => result.kind == :continuous_flow ? "Flow time" : "Iterations",
            "yTitle" => "Finite-time Lyapunov exponent",
            "title" => "$(session.system_label) — Lyapunov spectrum"
        )
    elseif analysis_type == "collocation"
        orbit = session.data["orbit_branch"]
        state_index = _as_int(get(orbit, "stateIndex", 1), 1)
        return Dict(
            "xTitle" => _as_string(get(orbit, "paramName", "parameter"), "parameter"),
            "yTitle" => "Orbit amplitude (x$(state_index) peak-to-peak)",
            "title" => "$(session.system_label) — Collocation orbits"
        )
    elseif analysis_type == "homoclinic"
        branch = session.data["homoclinic_branch"]
        names = get(branch, "paramNames", Any["primary", "secondary"])
        return Dict(
            "xTitle" => _as_string(names[2], "secondary"),
            "yTitle" => _as_string(names[1], "primary"),
            "title" => "$(session.system_label) — Homoclinic locus"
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
    elseif analysis_type == "filippov_grazing"
        return Dict(
            "xTitle" => "Time",
            "yTitle" => "Switching guard",
            "title" => "$(session.system_label) — Filippov grazing"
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
            "title" => "$(session.system_label) — Bifurcation map"
        )
    end

    return Dict(
        "xTitle" => "x",
        "yTitle" => "y",
        "title" => session.system_label
    )
end

const _CODIM2_OVERLAY_PALETTE = ["#111827", "#0f766e", "#ea580c", "#7c3aed"]
const _CODIM2_OVERLAY_DASHES = ["solid", "dash", "dot", "dashdot"]

function _codim2_curve_overlay_payload(curve::Codim2CurveResult, index::Int)
    valid = findall(curve.valid_mask)
    return Dict(
        "name" => "$(uppercase(String(curve.bifurcation_kind))) (period $(curve.period))",
        "x" => copy(curve.primary_values[valid]),
        "y" => copy(curve.secondary_values[valid]),
        "period" => curve.period,
        "bifurcationKind" => String(curve.bifurcation_kind),
        "engine" => String(curve.engine),
        "lineColor" => _CODIM2_OVERLAY_PALETTE[mod1(index, length(_CODIM2_OVERLAY_PALETTE))],
        "lineDash" => _CODIM2_OVERLAY_DASHES[mod1(index, length(_CODIM2_OVERLAY_DASHES))]
    )
end

# Convergence-curve payload for the full Lyapunov spectrum: one line per exponent showing its
# finite-time estimate against the accumulation horizon (iterations for maps, flow time for ODEs),
# plus a λ = 0 reference so the chaos threshold reads directly off the plot. Reuses the generic
# `scatter` plot kind — no bespoke frontend renderer.
function _lyapunov_spectrum_plot_payload(session::WorkbenchSession)
    result = session.data["lyapunov_spectrum"]
    n = size(result.convergence, 1)
    k = size(result.convergence, 2)
    horizon_unit = result.kind == :continuous_flow && n > 0 ? result.total_time / n : 1.0
    horizon = Float64[i * horizon_unit for i in 1:n]
    series = Dict{String, Any}[]
    for i in 1:k
        exponent = i <= length(result.exponents) ? result.exponents[i] : NaN
        push!(series, Dict{String, Any}(
            "name" => "λ$(i) → $(round(exponent; digits=5))",
            "x" => copy(horizon),
            "y" => Float64[result.convergence[j, i] for j in 1:n],
            "mode" => "lines"
        ))
    end
    if n > 0
        push!(series, Dict{String, Any}(
            "name" => "λ = 0",
            "x" => Float64[first(horizon), last(horizon)],
            "y" => Float64[0.0, 0.0],
            "mode" => "lines",
            "markerColor" => "#94a3b8"
        ))
    end
    return Dict(
        "kind" => "scatter",
        "layout" => _plot_layout_payload(session),
        "series" => series,
        "availableProperties" => String[]
    )
end

# Collocation orbit-branch payload: peak-to-peak orbit amplitude against the continuation parameter,
# split into stable / unstable / indeterminate series by the return-map monodromy stability code.
# `pointData` also exposes period and the raw arrays so the View tab can switch the X/Y axes
# (e.g. orbit period vs parameter). Reuses the generic `scatter` plot kind.
function _collocation_plot_payload(session::WorkbenchSession)
    orbit = session.data["orbit_branch"]
    params = Float64[_as_float(v) for v in get(orbit, "params", Float64[])]
    amplitude = Float64[_as_float(v) for v in get(orbit, "amplitude", Float64[])]
    periods = Float64[_as_float(v) for v in get(orbit, "periods", Float64[])]
    codes = Int[_as_int(v, -1) for v in get(orbit, "stabilityCode", Int[])]
    # Every per-orbit array must share one length so the series and pointData columns index
    # consistently; a partial/mismatched result (e.g. after restore) is truncated to the common
    # count rather than yielding misaligned points.
    n = minimum((length(params), length(amplitude), length(periods), length(codes)))
    params = params[1:n]
    amplitude = amplitude[1:n]
    periods = periods[1:n]
    codes = codes[1:n]
    group = (want) -> [i for i in 1:n if codes[i] == want]
    series = Dict{String, Any}[]
    for (want, name, color) in ((1, "Stable orbit", "#60a5fa"), (0, "Unstable orbit", "#f87171"), (-1, "Indeterminate", "#94a3b8"))
        idx = group(want)
        isempty(idx) && continue
        push!(series, Dict{String, Any}(
            "name" => name,
            "x" => params[idx],
            "y" => amplitude[idx],
            "mode" => "markers",
            "markerColor" => color
        ))
    end

    point_data = Dict{String, Any}(
        "param" => params,
        "amplitude" => amplitude,
        "period" => periods,
        "stabilityCode" => Float64[Float64(c) for c in codes],
        "pointIndex" => Float64[Float64(i) for i in 1:n]
    )
    return Dict(
        "kind" => "scatter",
        "layout" => _plot_layout_payload(session),
        "series" => series,
        "pointData" => point_data,
        "connectingOrbitSeedAvailable" => !isempty(_jsonish_dict(
            get(orbit, "connectingOrbitSeed", Dict{String, Any}()))),
        "availableProperties" => ["param", "amplitude", "period", "stabilityCode", "pointIndex"]
    )
end

function _homoclinic_plot_payload(session::WorkbenchSession)
    branch = session.data["homoclinic_branch"]
    primary = Float64[_as_float(value) for value in get(branch, "primaryValues", Any[])]
    secondary = Float64[_as_float(value) for value in get(branch, "secondaryValues", Any[])]
    return_times = Float64[_as_float(value) for value in get(branch, "returnTimes", Any[])]
    epsilon_start = Float64[_as_float(value) for value in get(branch, "epsilonStartValues", Any[])]
    epsilon_end = Float64[_as_float(value) for value in get(branch, "epsilonEndValues", Any[])]
    saddle_rows = get(branch, "saddles", Any[])
    target_saddle_rows = get(branch, "targetSaddles", Any[])
    n = minimum((
        length(primary), length(secondary), length(return_times),
        length(epsilon_start), length(epsilon_end),
    ))
    primary = primary[1:n]
    secondary = secondary[1:n]
    return_times = return_times[1:n]
    epsilon_start = epsilon_start[1:n]
    epsilon_end = epsilon_end[1:n]
    # Per-sample saddle norm: saddle_rows is a list of dim-many rows, each of length N.
    # Norm at index i = sqrt(sum_j saddle_rows[j][i]^2).
    saddle_norm = Float64[
        sqrt(sum(
            (_as_float(row[index], 0.0)^2 for row in saddle_rows if length(row) >= index);
            init=0.0,
        ))
        for index in 1:n
    ]
    target_saddle_norm = Float64[
        sqrt(sum(
            (_as_float(row[index], 0.0)^2 for row in target_saddle_rows if length(row) >= index);
            init=0.0,
        ))
        for index in 1:n
    ]
    raw_residuals = Float64[_as_float(value, NaN) for value in get(branch, "residuals", Any[])]
    residuals = length(raw_residuals) >= n ? raw_residuals[1:n] :
        vcat(raw_residuals, fill(NaN, n - length(raw_residuals)))
    raw_paths = [_as_string(v, "") for v in get(branch, "correctorPaths", Any[])]
    path_strings = length(raw_paths) >= n ? raw_paths[1:n] :
        vcat(raw_paths, fill("", n - length(raw_paths)))
    corrector_path_code = Float64[
        v == "newton" ? 1.0 : v == "fallback" ? 2.0 : 0.0 for v in path_strings
    ]
    connection_kind = _as_string(get(branch, "connectionKind", "homoclinic"), "homoclinic")
    series_name = connection_kind == "heteroclinic" ? "Heteroclinic locus" :
                  connection_kind == "saddle_cycle" ? "Saddle-cycle homoclinic locus" :
                  connection_kind == "cycle_connection" ? "Cycle-to-cycle connection locus" :
                  "Homoclinic locus"
    series = Dict{String, Any}[
        Dict(
            "name" => series_name,
            "x" => secondary,
            "y" => primary,
            "mode" => "lines+markers",
            "markerRole" => "accent",
        ),
    ]
    special_points = [_jsonish_dict(p) for p in get(branch, "specialPoints", Any[])]
    test_functions = _jsonish_dict(get(branch, "testFunctions", Dict{String, Any}()))
    test_statuses = _jsonish_dict(get(branch, "testStatuses", Dict{String, Any}()))
    if !isempty(special_points)
        push!(series, Dict(
            "name" => "Connection events",
            "x" => Float64[_as_float(get(item, "secondaryParam", NaN), NaN) for item in special_points],
            "y" => Float64[_as_float(get(item, "primaryParam", NaN), NaN) for item in special_points],
            "mode" => "markers",
            "markerRole" => "critical",
        ))
    end
    return Dict(
        "kind" => "scatter",
        "layout" => _plot_layout_payload(session),
        "series" => series,
        "connectionKind" => connection_kind,
        "specialPoints" => special_points,
        "testFunctions" => test_functions,
        "testStatuses" => test_statuses,
        "pointData" => Dict(
            "primary" => primary,
            "secondary" => secondary,
            "returnTime" => return_times,
            "epsilonStart" => epsilon_start,
            "epsilonEnd" => epsilon_end,
            "saddleNorm" => saddle_norm,
            "targetSaddleNorm" => target_saddle_norm,
            "residual" => residuals,
            "correctorPathCode" => corrector_path_code,
            "pointIndex" => Float64[Float64(index) for index in 1:n],
        ),
        "availableProperties" => [
            "primary", "secondary", "returnTime", "epsilonStart",
            "epsilonEnd", "saddleNorm", "targetSaddleNorm",
            "residual", "correctorPathCode", "pointIndex",
        ],
    )
end

# The defining-system engine returns a continued locus: every sample sits on the curve (no
# per-slice validity mask), and the samples already follow the curve arc, so they plot in order.
function _codim2_curve_overlay_payload(curve::Codim2ContinuationResult, index::Int)
    return Dict(
        "name" => "$(uppercase(String(curve.bifurcation_kind))) (period $(curve.period))",
        "x" => copy(curve.primary_values),
        "y" => copy(curve.secondary_values),
        "period" => curve.period,
        "bifurcationKind" => String(curve.bifurcation_kind),
        "engine" => String(curve.engine),
        "lineColor" => _CODIM2_OVERLAY_PALETTE[mod1(index, length(_CODIM2_OVERLAY_PALETTE))],
        "lineDash" => _CODIM2_OVERLAY_DASHES[mod1(index, length(_CODIM2_OVERLAY_DASHES))]
    )
end

# Compact payload for a single codim-2 organising point.  Heavy fields (state, multipliers) are
# intentionally dropped; the browser only needs coordinates, classification, and scalar diagnostics.
# NaN test values arrive as JSON null (isfinite guard); the frontend must treat null as unavailable.
function _codim2_special_point_payload(pt::Codim2SpecialPoint, curve_index::Int)
    nf_payload = if !isnothing(pt.normal_form)
        nf = pt.normal_form
        Dict{String, Any}(
            "kind" => String(nf.kind),
            "coefficientName" => String(nf.coefficient_name),
            "coefficient" => (!isnothing(nf.coefficient) && isfinite(nf.coefficient)) ? nf.coefficient : nothing,
            "criticality" => String(nf.criticality),
            "status" => String(nf.status),
            "convention" => String(nf.convention)
        )
    else
        nothing
    end
    c2nf = hasproperty(pt, :codim2_normal_form) ? getproperty(pt, :codim2_normal_form) : nothing
    c2nf_payload = if !isnothing(c2nf)
        nf = c2nf
        Dict{String, Any}(
            "kind" => String(nf.kind),
            "coefficientNames" => String.(nf.coefficient_names),
            "coefficients" => Any[isfinite(value) ? value : nothing for value in nf.coefficients],
            "criticality" => String(nf.criticality),
            "status" => String(nf.status),
            "convention" => String(nf.convention)
        )
    else
        nothing
    end
    return Dict{String, Any}(
        "kind" => String(pt.kind),
        "locusKind" => String(pt.locus_kind),
        "primaryParam" => pt.primary_param,
        "secondaryParam" => pt.secondary_param,
        "period" => pt.period,
        "converged" => pt.converged,
        "status" => String(pt.status),
        "testValue" => isfinite(pt.test_value) ? pt.test_value : nothing,
        "curveIndex" => curve_index,
        "normalForm" => nf_payload,
        "codim2NormalForm" => c2nf_payload
    )
end

function _codim2_special_points_payload(special_points_per_curve)
    result = Dict{String, Any}[]
    for (i, pts) in enumerate(special_points_per_curve)
        for pt in pts
            push!(result, _codim2_special_point_payload(pt, i))
        end
    end
    return result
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

function _lyapunov_diagram_plot_payload(
    session::WorkbenchSession,
    result::LyapunovDiagramResult;
    title::AbstractString="$(session.system_label) — Lyapunov diagram",
)
    stable_indices = findall(
        idx -> !(result.estimation_statuses[idx] == :ok &&
                 isfinite(result.exponents[idx]) &&
                 result.exponents[idx] > result.neutral_tolerance),
        eachindex(result.params),
    )
    unstable_indices = findall(
        idx -> result.estimation_statuses[idx] == :ok &&
               isfinite(result.exponents[idx]) &&
               result.exponents[idx] > result.neutral_tolerance,
        eachindex(result.params),
    )
    return Dict(
        "kind" => "scatter",
        "layout" => Dict(
            "xTitle" => String(result.param_name),
            "yTitle" => "Largest Lyapunov exponent",
            "title" => String(title),
        ),
        "series" => [
            Dict(
                "name" => "Non-positive / neutral exponent",
                "x" => result.params[stable_indices],
                "y" => result.exponents[stable_indices],
                "mode" => "markers",
                "markerColor" => "#60a5fa",
            ),
            Dict(
                "name" => "Positive exponent",
                "x" => result.params[unstable_indices],
                "y" => result.exponents[unstable_indices],
                "mode" => "markers",
                "markerColor" => "#f87171",
            ),
        ],
        "pointData" => _lyapunov_point_data_payload(result),
        "availableProperties" => [
            "param", "exponent", "sampleCount", "classificationCode",
            "estimationStatusCode", "stabilityCode", "pointIndex",
        ],
        "lyapunovMethod" => String(result.lyapunov_method),
    )
end

function _atlas_plot_payload(
    session::WorkbenchSession,
    result::AtlasResult,
    snapshot::Union{Nothing, WorkbenchSnapshot};
    title::AbstractString="$(session.system_label) — Branch atlas",
    for_export::Bool=false,
    snapshot_payload=nothing,
    use_snapshot_payload::Bool=false,
)
    bf = result.brute_force
    brute_force_properties = ["param", _state_axis_labels(size(bf.points, 2))..., "pointIndex"]
    return Dict(
        "kind" => "overlay",
        "layout" => Dict(
            "xTitle" => String(bf.param_name),
            "yTitle" => "x (Poincaré section)",
            "title" => String(title),
        ),
        "bruteForce" => for_export ? Dict(
            "x" => copy(bf.params),
            "y" => copy(bf.points[:, 1]),
            "pointData" => _point_data_payload(bf.params, bf.points),
            "availableProperties" => brute_force_properties,
            "stateLabels" => _state_axis_labels(size(bf.points, 2)),
            "totalCount" => length(bf.params),
        ) : _brute_force_cloud_manifest(bf),
        "currentSnapshot" => use_snapshot_payload ? snapshot_payload :
            (isnothing(snapshot) ? nothing :
             _snapshot_payload(session, snapshot; for_export=for_export)),
        "previewSnapshot" => nothing,
        "atlas" => Dict(
            "windows" => [_atlas_window_payload(window) for window in result.windows],
            "gaps" => [_atlas_gap_payload(gap) for gap in result.gaps],
            "seedPoints" => _atlas_seed_point_payload(result),
            "coverageSummary" => _plain(result.coverage_summary),
        ),
    )
end

function _robust_chaos_basin_evidence_plot_payload(
    session::WorkbenchSession,
    evidence::RobustChaosEvidence,
)
    classes = evidence.basin_classifications
    code_by_class = Dict(
        :unresolved => 0,
        :chaotic => 1,
        :non_chaotic => 2,
        :periodic => 3,
    )
    codes = map(value -> get(code_by_class, value, 0), classes)
    labels = map(value -> replace(String(value), '_' => ' '), classes)
    state_labels = _state_axis_labels(session.system.dim)
    x_label = get(state_labels, evidence.basins.x_index, "x$(evidence.basins.x_index)")
    y_label = get(state_labels, evidence.basins.y_index, "x$(evidence.basins.y_index)")
    return Dict(
        "kind" => "heatmap",
        "layout" => Dict(
            "xTitle" => "Initial $x_label",
            "yTitle" => "Initial $y_label",
            "title" => "$(session.system_label) — Certificate basin classifications",
        ),
        "x" => copy(evidence.basins.x_grid),
        "y" => copy(evidence.basins.y_grid),
        "z" => _matrix_row_payload(permutedims(codes)),
        "cellLabels" => _matrix_row_payload(permutedims(labels)),
        "categoricalLabels" => ["Unresolved", "Chaotic", "Non-chaotic", "Periodic"],
        "categoricalColors" => ["#64748b", "#f87171", "#60a5fa", "#a78bfa"],
        "colorbarTitle" => "Certificate class",
    )
end

function _robust_chaos_evidence_plot_payload(
    session::WorkbenchSession,
    view::AbstractString,
)
    evidence = get(session.data, "robust_chaos_evidence", nothing)
    evidence isa RobustChaosEvidence || error(
        "This certificate was saved without retained evidence views; rerun it to inspect the layers.")
    if view == "lyapunov"
        return _lyapunov_diagram_plot_payload(
            session,
            evidence.lyapunov;
            title="$(session.system_label) — Certificate Lyapunov evidence",
        )
    elseif view == "atlas"
        snapshot = get(session.data, "robust_chaos_atlas_snapshot", nothing)
        snapshot isa WorkbenchSnapshot || error(
            "The retained certificate atlas snapshot is unavailable; rerun the certificate.")
        return _atlas_plot_payload(
            session,
            evidence.atlas,
            snapshot;
            title="$(session.system_label) — Certificate atlas evidence",
        )
    elseif view == "basins"
        return _robust_chaos_basin_evidence_plot_payload(session, evidence)
    end
    error("Unknown certificate evidence view '$view'. Choose lyapunov, atlas, or basins.")
end

# Branch-reachability plot payload: one matched-fraction curve per source branch across the parameter
# knots, plus a bounded per-knot census (seven category counts over the stated full seed denominator +
# per-branch period/stable/covered/confidence/fraction). The heavy per-cell assignment/status/distance
# matrices stay in the library-owned serialization; they are never expanded into the normal payload.
function _reachability_plot_payload(session::WorkbenchSession)
    result = session.data["branch_reachability"]
    diagnostics = get(session.data, "diagnostics", Dict{String, Any}())
    params = Float64[s.param for s in result.samples]
    branch_ids = collect(result.branch_ids)
    branch_periods = collect(result.branch_periods)

    series = Vector{Dict{String, Any}}(undef, length(branch_ids))
    for k in eachindex(branch_ids)
        fractions = Float64[
            get(_branch_reachability_fractions(s), branch_ids[k], NaN) for s in result.samples]
        series[k] = Dict{String, Any}(
            "branchId" => branch_ids[k],
            "period" => k <= length(branch_periods) ? branch_periods[k] : 0,
            "fractions" => fractions,
        )
    end

    knots = Vector{Dict{String, Any}}(undef, length(result.samples))
    for (i, s) in enumerate(result.samples)
        counts = _reachability_category_counts(s)
        fracs = _reachability_category_fractions(s)
        branches = Vector{Dict{String, Any}}(undef, length(s.branch_ids))
        for k in eachindex(s.branch_ids)
            branches[k] = Dict{String, Any}(
                "branchId" => s.branch_ids[k],
                "period" => s.branch_periods[k],
                "stable" => s.branch_stable[k],
                "covered" => s.branch_covered[k],
                "confidence" => s.branch_confidence[k],
                "matchedCount" => s.matched_counts[k],
                "matchedFraction" => s.matched_fractions[k],
            )
        end
        knots[i] = Dict{String, Any}(
            "param" => s.param,
            "counts" => Dict{String, Any}(
                "matched" => counts.matched,
                "unmatched" => counts.unmatched,
                "aperiodic" => counts.aperiodic,
                "diverged" => counts.diverged,
                "unresolved" => counts.unresolved,
                "stabilityMismatch" => counts.stability_mismatch,
                "outsideCoverage" => counts.outside_coverage,
                "total" => counts.total,
            ),
            "fractions" => Dict{String, Any}(
                "matched" => fracs.matched,
                "unmatched" => fracs.unmatched,
                "aperiodic" => fracs.aperiodic,
                "diverged" => fracs.diverged,
                "unresolved" => fracs.unresolved,
                "stabilityMismatch" => fracs.stability_mismatch,
                "outsideCoverage" => fracs.outside_coverage,
            ),
            "branches" => branches,
        )
    end

    return Dict{String, Any}(
        "kind" => "reachability",
        "layout" => _plot_layout_payload(session),
        "paramName" => String(result.param_name),
        "params" => params,
        "branchIds" => branch_ids,
        "branchPeriods" => branch_periods,
        "series" => series,
        "knots" => knots,
        "seedGrid" => get(diagnostics, "seedGrid", Dict{String, Any}()),
        "sourceReuse" => get(diagnostics, "sourceReuse", Dict{String, Any}()),
    )
end

# Tolerance-regime-map plot payload: the derived heatmap layers the UI can switch between. Unknown and
# out-of-domain probabilities are shipped as *separate* layers (never combined), and the Wilson
# interval bounds/standard error ride alongside for the nominal-probability confidence overlay.
function _tolerance_map_plot_payload(session::WorkbenchSession)
    result = session.data["tolerance_map"]
    diagnostics = get(session.data, "diagnostics", Dict{String, Any}())
    return Dict{String, Any}(
        "kind" => "toleranceHeatmap",
        "layout" => _plot_layout_payload(session),
        "x" => copy(result.a_grid),
        "y" => copy(result.b_grid),
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "regimeLabels" => collect(result.regime_labels),
        "maxPeriod" => isempty(result.regime_labels) ? 0 : maximum(result.regime_labels),
        "layers" => Dict{String, Any}(
            "nominalProbability" => _matrix_row_payload(result.nominal_probability'),
            "nominalRegime" => _matrix_row_payload(result.nominal_regime'),
            "dominantRegime" => _matrix_row_payload(result.dominant_regime'),
            "dominantProbability" => _matrix_row_payload(result.dominant_probability'),
            "entropy" => _matrix_row_payload(result.entropy'),
            "unknownProbability" => _matrix_row_payload(result.unknown_probability'),
            "oodProbability" => _matrix_row_payload(result.out_of_domain_probability'),
        ),
        "nominalResolved" => _matrix_row_payload(result.nominal_resolved'),
        "wilson" => Dict{String, Any}(
            "lower" => _matrix_row_payload(result.nominal_ci_lower'),
            "upper" => _matrix_row_payload(result.nominal_ci_upper'),
            "standardError" => _matrix_row_payload(result.nominal_standard_error'),
        ),
        "nSamples" => result.n_samples,
        "nEffective" => result.n_effective,
        "seed" => string(result.seed),
        "toleranceA" => _tolerance_descriptor(result.tolerance_a),
        "toleranceB" => _tolerance_descriptor(result.tolerance_b),
        "statusEvidence" => result.status_evidence,
        "convention" => result.convention,
        "summary" => _tolerance_summary_payload(result),
        "sourceReuse" => get(diagnostics, "sourceReuse", Dict{String, Any}()),
    )
end

_tolerance_descriptor(tol::UniformTolerance) = Dict{String, Any}("kind" => "uniform", "scale" => tol.half_width)
_tolerance_descriptor(tol::GaussianTolerance) = Dict{String, Any}("kind" => "gaussian", "scale" => tol.std)
_tolerance_descriptor(::AbstractTolerance) = Dict{String, Any}("kind" => "unknown", "scale" => 0.0)

function _tolerance_summary_payload(result)
    s = _tolerance_regime_summary(result)
    return Dict{String, Any}(
        "nCells" => s.n_cells,
        "nRegimes" => s.n_regimes,
        "nEffective" => s.n_effective,
        "meanNominalProbability" => s.mean_nominal_probability,
        "meanEntropy" => s.mean_entropy,
        "meanOutOfDomainProbability" => s.mean_out_of_domain_probability,
        "meanUnknownProbability" => s.mean_unknown_probability,
    )
end

# Regime-boundary margin view (lazy /regime-boundary route). `mode` selects the margin surface:
# "euclidean" (isotropic cell-centre distance), "a" (single-parameter drift along the A axis), or
# "b" (along the B axis). Distances carry special-float meaning (Inf = no boundary on that grid line,
# NaN = invalid/unknown cell), so they are wire-encoded with tokens the frontend decodes. Parallel
# boolean masks let the UI blank unknown cells and annotate edge-censored (≥) lower bounds.
const _REGIME_BOUNDARY_MODES = ("euclidean", "a", "b")

function _regime_boundary_view_payload(session::WorkbenchSession, result, mode::AbstractString)
    mode in _REGIME_BOUNDARY_MODES || throw(ArgumentError(
        "Unknown regime-boundary mode '$mode'; choose euclidean, a, or b."))
    distance = mode == "a" ? result.distance_a : (mode == "b" ? result.distance_b : result.distance)
    summary = _regime_boundary_summary(result)
    return Dict{String, Any}(
        "kind" => "regimeBoundary",
        "layout" => _plot_layout_payload(session),
        "mode" => mode,
        "x" => copy(result.a_grid),
        "y" => copy(result.b_grid),
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "z" => _special_float_row_payload(distance'),
        "labels" => _matrix_row_payload(result.labels'),
        "valid" => _matrix_row_payload(result.valid'),
        "resolved" => _matrix_row_payload(result.resolved'),
        "boundaryMask" => _matrix_row_payload(result.boundary_mask'),
        "boundaryKind" => _matrix_row_payload(result.boundary_kind'),
        "edgeCensored" => _matrix_row_payload(result.edge_censored'),
        "edgePolicy" => String(result.edge_policy),
        "statusEvidence" => result.status_evidence,
        "convention" => result.convention,
        "summary" => Dict{String, Any}(
            "nCells" => summary.n_cells,
            "nValid" => summary.n_valid,
            "nUnknown" => summary.n_unknown,
            "nBoundary" => summary.n_boundary,
            "nEdgeCensored" => summary.n_edge_censored,
            "minMargin" => summary.min_margin,
            "medianMargin" => summary.median_margin,
        ),
    )
end

function _regime_boundary_config_from_query(query::AbstractDict)
    edge_policy = lowercase(_as_string(get(query, "edgePolicy", "censored"), "censored"))
    edge_policy in ("censored", "boundary", "ignore") || throw(ArgumentError(
        "Unknown regime-boundary edge policy '$edge_policy'; choose censored, boundary, or ignore."))
    return RegimeBoundaryConfig(
        edge_policy = Symbol(edge_policy),
        aperiodic_is_regime = _as_bool(get(query, "aperiodicIsRegime", nothing), true),
        diverged_is_regime = _as_bool(get(query, "divergedIsRegime", nothing), true),
    )
end

# Lazily derive (and in-session cache) the regime-boundary margins for a bifurcation-map session.
# This is a cheap deterministic transform of the existing periodicity grid: no new session, no result
# file, and no on-disk cache write. Results are memoised per config on the live session object, so a
# restored map session recomputes on first request but reuses thereafter. `_serialize_session_data`
# ignores the cache key, so it never bloats saved sessions.
function _regime_boundary_result_cached!(session::WorkbenchSession, map_result, config, config_key::AbstractString)
    cached = lock(_WORKBENCH_LOCK) do
        cache = get(session.data, "_regime_boundary_cache", nothing)
        cache isa AbstractDict ? get(cache, config_key, nothing) : nothing
    end
    cached isa RegimeBoundaryResult && return cached
    result = _regime_boundary_distances(map_result; config=config)
    lock(_WORKBENCH_LOCK) do
        cache = get(session.data, "_regime_boundary_cache", nothing)
        if !(cache isa AbstractDict)
            cache = Dict{String, Any}()
            session.data["_regime_boundary_cache"] = cache
        end
        cache[config_key] = result
    end
    return result
end

function _regime_boundary_route_payload(session::WorkbenchSession, query::AbstractDict)
    session.analysis_type == "bifurcation_map" || throw(ArgumentError(
        "Regime-boundary margins are available only for bifurcation-map sessions; this is a '$(session.analysis_type)' session."))
    map_result = get(session.data, "bifurcation_map", nothing)
    map_result isa BifurcationMapResult || throw(ArgumentError(
        "This session does not hold a bifurcation-map result to derive margins from."))
    mode = lowercase(_as_string(get(query, "mode", "euclidean"), "euclidean"))
    mode in _REGIME_BOUNDARY_MODES || throw(ArgumentError(
        "Unknown regime-boundary mode '$mode'; choose euclidean, a, or b."))
    config = _regime_boundary_config_from_query(query)
    config_key = string(config.edge_policy, ':', config.aperiodic_is_regime, ':', config.diverged_is_regime)
    result = _regime_boundary_result_cached!(session, map_result, config, config_key)
    return _regime_boundary_view_payload(session, result, mode)
end

const _CHAOS_DESIGN_CANDIDATE_PAYLOAD_CAP = 100

function _chaos_design_candidate_payload(c)
    Dict{String, Any}(
        "designValues" => collect(Float64, c.design_values),
        "certificate" => Dict{String, Any}(
            "overallVerdict" => String(c.certificate.overall_verdict),
            "robustnessScore" => _plain(c.certificate.robustness_score),
            "paramMin" => _plain(c.certificate.param_min),
            "paramMax" => _plain(c.certificate.param_max),
        ),
        "signalStatus" => String(c.signal_status),
        "amplitude" => isnothing(c.amplitude) ? nothing : _plain(c.amplitude),
        "spectralFlatness" => isnothing(c.spectral_flatness_value) ? nothing : _plain(c.spectral_flatness_value),
        "feasible" => c.feasible,
        "amplitudeScore" => _plain(c.amplitude_score),
        "flatnessScore" => _plain(c.flatness_score),
        "objective" => _plain(c.objective),
    )
end

function _chaos_design_plot_payload(session::WorkbenchSession, result)
    variables = result.variables
    operating_band = collect(result.operating_band)

    op_param_name = _as_string(get(session.run_config, "bifurcationParam", ""), "")

    design_param_name = isempty(variables) ? "" : String(variables[1].name)
    design_param_bounds = isempty(variables) ? [0.0, 1.0] :
        [variables[1].lower, variables[1].upper]

    target = result.target
    target_payload = Dict{String, Any}(
        "minAmplitude" => _plain(target.min_amplitude),
        "maxAmplitude" => isinf(target.max_amplitude) ? nothing : _plain(target.max_amplitude),
        "minSpectralFlatness" => _plain(target.min_spectral_flatness),
        "minRobustnessScore" => _plain(target.min_robustness_score),
    )

    ranked = result.ranked_candidates
    total_candidates = length(ranked)
    capped = ranked[1:min(_CHAOS_DESIGN_CANDIDATE_PAYLOAD_CAP, total_candidates)]

    Dict{String, Any}(
        "kind" => "chaos_design",
        "layout" => _plot_layout_payload(session),
        "systemName" => result.system_name,
        "operatingBand" => operating_band,
        "operatingParamName" => op_param_name,
        "designParamName" => design_param_name,
        "designParamBounds" => design_param_bounds,
        "target" => target_payload,
        "nEvaluated" => result.n_evaluated,
        "nFeasible" => result.n_feasible,
        "budgetReached" => result.budget_reached,
        "refinementLevelsCompleted" => result.refinement_levels_completed,
        "bestCandidate" => isnothing(result.best_candidate) ? nothing :
            _chaos_design_candidate_payload(result.best_candidate),
        "rankedCandidates" => [_chaos_design_candidate_payload(c) for c in capped],
        "totalCandidates" => total_candidates,
    )
end

function _plot_payload(session::WorkbenchSession;
                       omit_current_snapshot::Bool=false,
                       current_family_metadata::Union{Nothing, AbstractDict}=nothing,
                       preview_family_metadata::Union{Nothing, AbstractDict}=nothing,
                       for_export::Bool=false,
                       boundary_limit::Int=_ADAPTIVE_BOUNDARY_CAP,
                       export_width::Int=_ADAPTIVE_RASTER_MAX_DIM,
                       export_height::Int=_ADAPTIVE_RASTER_MAX_DIM)
    if !for_export && !omit_current_snapshot && isnothing(session.preview_snapshot)
        cached_plot = get(session.data, "_display_plot_payload", nothing)
        cached_plot isa AbstractDict && return cached_plot
    end
    current_payload = isnothing(session.current_snapshot) ? nothing :
        (omit_current_snapshot ? _omitted_snapshot_payload(session.current_snapshot)
                               : _snapshot_payload(
                                   session, session.current_snapshot, current_family_metadata;
                                   for_export=for_export))
    preview_payload = isnothing(session.preview_snapshot) ? nothing :
        _snapshot_payload(
            session, session.preview_snapshot, preview_family_metadata;
            for_export=for_export)
    analysis_type = session.analysis_type
    if analysis_type == "atlas"
        result = session.data["atlas_result"]
        payload = _atlas_plot_payload(
            session,
            result,
            session.current_snapshot;
            for_export=for_export,
            snapshot_payload=current_payload,
            use_snapshot_payload=true,
        )
        payload["previewSnapshot"] = preview_payload
        return payload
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
        return for_export ? Dict(
            "kind" => "scatter",
            "layout" => _plot_layout_payload(session),
            "series" => [Dict("name" => "Brute force", "x" => copy(bf.params), "y" => copy(bf.points[:, 1]), "mode" => "markers")],
            "pointData" => _point_data_payload(bf.params, bf.points),
            "availableProperties" => ["param", _state_axis_labels(size(bf.points, 2))..., "pointIndex"],
            "totalCount" => length(bf.params),
        ) : Dict(
            "kind" => "scatter",
            "layout" => _plot_layout_payload(session),
            "series" => [Dict("name" => "Brute force", "x" => Float64[], "y" => Float64[], "mode" => "markers")],
            "pointData" => Dict{String, Any}(),
            "availableProperties" => ["param", _state_axis_labels(size(bf.points, 2))..., "pointIndex"],
            "stateLabels" => _state_axis_labels(size(bf.points, 2)),
            "lazyCloud" => _brute_force_cloud_manifest(bf),
            "totalCount" => length(bf.params),
        )
    elseif analysis_type == "lyapunov_diagram"
        result = session.data["lyapunov_diagram"]
        return _lyapunov_diagram_plot_payload(session, result)
    elseif analysis_type == "lyapunov_spectrum"
        return _lyapunov_spectrum_plot_payload(session)
    elseif analysis_type == "collocation"
        return _collocation_plot_payload(session)
    elseif analysis_type == "homoclinic"
        return _homoclinic_plot_payload(session)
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
            "analysisType" => "lyapunov_field",
            "layout" => _plot_layout_payload(session),
            "x" => copy(result.a_grid),
            "y" => copy(result.b_grid),
            "z" => _matrix_row_payload(result.exponents'),
            "colorbarTitle" => "Largest Lyapunov exponent",
            "maxPeriod" => 1,
            "zeroLabel" => "0",
            "lyapunovLayer" => layer,
            "computeBackend" => String(result.compute_backend),
            "lyapunovMethod" => String(_lyapunov_field_method(result)),
            "normalization" => String(_lyapunov_field_normalization(result))
        )
    elseif analysis_type == "codim2_curves"
        result = session.data["bifurcation_map"]
        payload = Dict(
            "kind" => "heatmap",
            "layout" => _plot_layout_payload(session),
            "x" => copy(result.a_grid),
            "y" => copy(result.b_grid),
            "z" => _matrix_row_payload(result.periodicity'),
            "colorbarTitle" => "Classification",
            "maxPeriod" => result.max_period,
            "zeroLabel" => "Unresolved / high-period",
            "curveOverlays" => [_codim2_curve_overlay_payload(curve, idx) for (idx, curve) in enumerate(get(session.data, "codim2_curves", Codim2CurveResult[]))],
            "codim2SpecialPoints" => _codim2_special_points_payload(
                get(session.data, "codim2_special_points", Vector{Codim2SpecialPoint}[])),
            "computeBackend" => String(result.compute_backend)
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
    elseif analysis_type == "filippov_grazing"
        locus = get(session.data, "filippov_locus", nothing)
        if !isnothing(locus)
            return Dict(
                "kind" => "filippov",
                "layout" => _plot_layout_payload(session),
                "mode" => "locus",
                "locus" => _serialize_filippov_grazing_locus_result(locus),
                "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
            )
        end
        result = get(session.data, "filippov_grazing", nothing)
        isnothing(result) && return Dict("kind" => "empty", "layout" => _plot_layout_payload(session))
        return Dict(
            "kind" => "filippov",
            "layout" => _plot_layout_payload(session),
            "mode" => "points",
            "grazing" => _serialize_filippov_grazing_result(result),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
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
            "colorbarTitle" => "Classification",
            "maxPeriod" => result.max_period,
            "zeroLabel" => "Unresolved / high-period",
            "computeBackend" => String(result.compute_backend)
        )
    elseif analysis_type == "bifurcation_map"
        # Adaptive mode: emit adaptiveHeatmap payload when the session holds an AdaptiveMapResult.
        if haskey(session.data, "adaptive_map") && session.data["adaptive_map"] isa AdaptiveMapResult
            return _adaptive_heatmap_plot_payload(
                session;
                boundary_limit=boundary_limit,
                raster_width=for_export ? export_width : _ADAPTIVE_RASTER_MAX_DIM,
                raster_height=for_export ? export_height : _ADAPTIVE_RASTER_MAX_DIM,
            )
        end
        result = session.data["bifurcation_map"]
        payload = Dict(
            "kind" => "heatmap",
            "layout" => _plot_layout_payload(session),
            "x" => copy(result.a_grid),
            "y" => copy(result.b_grid),
            "z" => _matrix_row_payload(result.periodicity'),
            "colorbarTitle" => "Classification",
            "maxPeriod" => result.max_period,
            "zeroLabel" => "Unresolved / high-period",
            "computeBackend" => String(result.compute_backend)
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
        return payload
    end

    if analysis_type == "robust_chaos"
        cert = get(session.data, "robust_chaos_certificate", nothing)
        isnothing(cert) && return Dict("kind" => "empty", "layout" => _plot_layout_payload(session))
        return Dict(
            "kind" => "certificate",
            "layout" => _plot_layout_payload(session),
            "certificate" => _serialize_robust_chaos_certificate(cert),
            "evidenceViews" => get(session.data, "robust_chaos_evidence", nothing) isa RobustChaosEvidence ?
                ["lyapunov", "atlas", "basins"] : String[],
        )
    end

    if analysis_type == "robust_chaos_region"
        result = get(session.data, "robust_chaos_region_result", nothing)
        isnothing(result) && return Dict("kind" => "empty", "layout" => _plot_layout_payload(session))
        return Dict(
            "kind" => "regionCertificate",
            "layout" => _plot_layout_payload(session),
            "result" => _serialize_robust_chaos_region_result(result),
        )
    end

    if analysis_type == "chaos_design"
        result = get(session.data, "chaos_design_result", nothing)
        isnothing(result) && return Dict("kind" => "empty", "layout" => _plot_layout_payload(session))
        return _chaos_design_plot_payload(session, result)
    end

    if analysis_type == "branch_reachability"
        return _reachability_plot_payload(session)
    end

    if analysis_type == "tolerance_map"
        return _tolerance_map_plot_payload(session)
    end

    return Dict("kind" => "empty", "layout" => _plot_layout_payload(session))
end
