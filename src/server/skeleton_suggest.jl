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

