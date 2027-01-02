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
    merged_run_config = _workbench_normalize_compute_backend(
        analysis_type, sys isa ContinuousODE ? "continuous" : "discrete", merged_run_config)
    base_params = _resolve_base_params(sys, get(merged_run_config, "analysisParams", Dict{String, Any}()), default_params)
    sources = _resolve_workbench_analysis_sources(
        analysis_type, sys, system_key, resolved_options, import_source,
        base_params, merged_run_config)
    merged_run_config = sources.run_config
    result_key = _workbench_result_key(
        analysis_type, system_key, resolved_options, import_source, base_params,
        sources.key_config)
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
        grid_files = _matching_grid_cache_files(grid_expected; cache_type="sample", analysis_type="brute_force", dir=_workbench_sweep_cache_dir())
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
            min_crossing_time=_workbench_min_crossing_time(merged_run_config)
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
            lyapunov_method=_workbench_lyapunov_method(merged_run_config),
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
        # grid (2D) + sweep (1D brute-force) caches are both grid-family artifacts.
        grid_files = vcat(_workbench_cache_files(_workbench_grid_cache_dir()),
                          _workbench_cache_files(_workbench_sweep_cache_dir()))
    elseif scope == "matching"
        targets = _matching_workbench_cache_targets(payload)
        result_files = get(targets, "resultFiles", String[])
        skeleton_files = get(targets, "skeletonFiles", String[])
        grid_files = get(targets, "gridFiles", String[])
    else
        error("Unknown cache clear scope '$scope'.")
    end

    display_files = String[_workbench_display_cache_path(file) for file in result_files]
    removed_results = _remove_files(vcat(result_files, display_files))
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

"""Cheap per-directory cache usage for `GET /api/cache/stats` — file counts
and byte totals only, never opening the JLD2 artifacts."""
function _workbench_cache_stats()
    entries = Any[]
    total_files = 0
    total_bytes = Int64(0)
    for (key, label, dir) in (
        ("results", "Analysis results", _workbench_result_dir()),
        ("skeletons", "Periodic skeletons", _workbench_skeleton_cache_dir()),
        ("grids", "2D map grids", _workbench_grid_cache_dir()),
        ("sweeps", "Brute-force sweeps", _workbench_sweep_cache_dir()),
    )
        files = _workbench_cache_files(dir)
        bytes = isempty(files) ? Int64(0) : sum(Int64(stat(file).size) for file in files)
        total_files += length(files)
        total_bytes += bytes
        push!(entries, Dict{String, Any}(
            "key" => key,
            "label" => label,
            "fileCount" => length(files),
            "sizeBytes" => bytes,
        ))
    end
    return Dict{String, Any}(
        "caches" => entries,
        "totalFiles" => total_files,
        "totalBytes" => total_bytes,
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
                                            diagnostic_max_points::Int=0,
                                            attach_numerics::Bool=true)
    window_lookup = Dict(window.id => window for window in result.windows)
    entries = WorkbenchBranchEntry[]
    for record in result.branch_records
        # DynamicsKit trims every recovered branch before coverage accounting
        # and before constructing AtlasBranchRecord. Treat that library-owned
        # branch as canonical instead of repeating hundreds of return-map solves.
        branch = record.branch
        source = _as_string(get(record.diagnostics, "source", "atlas-initial"), "atlas-initial")
        window = get(window_lookup, record.window_id, nothing)
        recovery_diagnostics = get(record.diagnostics, "recoveryDiagnostics", Dict{String, Any}())
        trim_diagnostics = recovery_diagnostics isa AbstractDict ?
            get(recovery_diagnostics, "minimalPeriodTrim", nothing) : nothing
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
                "minimalPeriodTrim" => trim_diagnostics,
                "atlasCanonicalTrim" => true,
            )),
            system=sys,
            base_params=base_params,
            linked_param_indices=config.linked_param_indices,
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            diagnostic_max_points=diagnostic_max_points,
            attach_numerics=attach_numerics,
        )
        push!(entries, _branch_entry(branch; source=source, metadata=metadata))
    end
    return entries
end

function _discrete_candidate_outcome(work::Function, failure::Dict{String, Any})
    try
        return (branch=work(), failure=nothing)
    catch err
        (err isa InterruptException || err isa WorkbenchAbortedError) && rethrow()
        failure["message"] = _continuation_error_message(err)
        return (branch=nothing, failure=failure)
    end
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
                                      threaded_branches::Bool=false,
                                      on_error::Union{Nothing, Function}=nothing)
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

    candidate_work = [
        () -> continuation_branch(sys, cont_config, period; initial_point=seed.point, params=local_params)
        for seed in seeds
    ]
    failures = [
        Dict{String, Any}(
            "period" => period,
            "skeletonParam" => skeleton_param,
            "seedIndex" => index,
        )
        for index in eachindex(seeds)
    ]
    outcomes = if threaded_branches && Threads.nthreads() > 1 && length(seeds) > 1
        tasks = map(eachindex(candidate_work)) do index
            Threads.@spawn _discrete_candidate_outcome(candidate_work[index], failures[index])
        end
        fetch.(tasks)
    else
        [_discrete_candidate_outcome(candidate_work[index], failures[index]) for index in eachindex(candidate_work)]
    end

    branches = BranchResult[]
    for outcome in outcomes
        if isnothing(outcome.failure)
            push!(branches, outcome.branch)
        else
            !isnothing(on_error) && on_error(outcome.failure)
        end
    end
    return branches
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
                                   threaded_branches::Bool=false,
                                   on_error::Union{Nothing, Function}=nothing)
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
                threaded_branches=threaded_branches,
                on_error=on_error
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
    continuation_failures = Dict{String, Any}[]
    record_discrete_failure = function(failure::Dict{String, Any})
        push!(continuation_failures, failure)
        if !isnothing(log)
            log(
                "WARNING: skipped non-convergent P$(failure["period"]) candidate " *
                "$(failure["seedIndex"]) at skeleton parameter $(failure["skeletonParam"]): " *
                failure["message"]
            )
        end
        return nothing
    end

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
                threaded_branches=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
                on_error=record_discrete_failure
            )
            for period in periods
        ]; init=BranchResult[])
    end
    resolved_periods = sort(unique(branch.period for branch in branches))
    unresolved_periods = setdiff(periods, resolved_periods)
    if isempty(branches)
        details = isempty(continuation_failures) ? "" :
                  " First failure: $(continuation_failures[1]["message"])"
        error("No continuation branches converged for requested periods $(periods).$(details)")
    end
    diagnostics = Dict{String, Any}(
        "requestedPeriods" => periods,
        "resolvedPeriods" => resolved_periods,
        "unresolvedPeriods" => unresolved_periods,
        "continuationFailures" => continuation_failures,
        "incomplete" => !isempty(unresolved_periods),
    )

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
    map_special_points = _continuation_map_special_points(sys, entries, base_params, cont_config, run_config;
        solver=solver, reltol=reltol, abstol=abstol, log=log)
    border_collision_points = _continuation_border_collision_points(sys, entries, base_params, cont_config; log=log)
    return Dict(
        "cont_config" => cont_config,
        "search_min" => search_min,
        "search_max" => search_max,
        "periods" => periods,
        "skeleton_params" => skeleton_params,
        "map_special_points" => map_special_points,
        "border_collision_points" => border_collision_points,
        "diagnostics" => diagnostics,
    ), snapshot
end

# Map fold/flip/NS points keyed by branch identity.
# The payload layer places each point against its branch trace and carries the attached
# normal-form classification into hover/inspection views.
function _continuation_map_special_points(sys::DynamicalSystem,
                                          entries::Vector{WorkbenchBranchEntry},
                                          base_params::Vector{Float64},
                                          cont_config::ContinuationConfig,
                                          run_config::Dict{String, Any};
                                          solver=nothing,
                                          reltol::Float64=1e-8,
                                          abstol::Float64=1e-8,
                                          log::Union{Nothing, Function}=nothing)
    sets = Dict{String, Any}()
    _as_bool(get(run_config, "detectMapSpecialPoints", true), true) || return sets
    is_ode = sys isa ContinuousODE
    for entry in entries
        located = Dict{String, Any}[]
        try
            points = if is_ode
                _map_special_points(sys, entry.branch, base_params;
                    linked_param_indices=cont_config.linked_param_indices,
                    ode_jacobian_method=cont_config.ode_jacobian_method,
                    solver=solver, reltol=reltol, abstol=abstol,
                    min_crossing_time=_workbench_min_crossing_time(run_config))
            else
                _map_special_points(sys, entry.branch, base_params;
                    linked_param_indices=cont_config.linked_param_indices)
            end
            for sp in points
                push!(located, Dict{String, Any}(
                    "type" => String(sp.kind),
                    "param" => sp.param,
                    "period" => sp.period,
                    "converged" => sp.converged,
                    "criticalMultiplier" => [
                        real(sp.critical_multiplier),
                        imag(sp.critical_multiplier),
                    ],
                    "normalForm" => isnothing(sp.normal_form) ? nothing :
                                    _serialize_map_normal_form(sp.normal_form),
                ))
            end
        catch err
            err isa InterruptException && rethrow()
            !isnothing(log) && log("WARNING: map special-point detection failed for branch $(entry.id): $(sprint(showerror, err))")
        end
        sets[entry.id] = located
    end
    return sets
end

function _ensure_map_special_points!(session::WorkbenchSession,
                                     entries::Vector{WorkbenchBranchEntry},
                                     cont_config::ContinuationConfig;
                                     log::Union{Nothing, Function}=nothing)
    raw_sets = get(session.data, "map_special_points", nothing)
    sets = raw_sets isa AbstractDict ?
           Dict{String, Any}(String(k) => v for (k, v) in pairs(raw_sets)) :
           Dict{String, Any}()
    pending = [entry for entry in entries if !haskey(sets, entry.id)]
    isempty(pending) && return sets

    merge!(sets, _continuation_map_special_points(
        session.system,
        pending,
        session.base_params,
        cont_config,
        session.run_config;
        solver=session.system isa ContinuousODE ? _session_solver(session) : nothing,
        reltol=_session_reltol(session),
        abstol=_session_abstol(session),
        log=log,
    ))
    session.data["map_special_points"] = sets
    return sets
end

# Border-collision (BCB) points keyed by branch identity. Automatic and unconditional for
# continuous piecewise-smooth `DiscreteMap` systems that declare switching events; every other
# system (ODEs, smooth maps, maps without guards) yields an empty set so the payload layer emits no
# BCB markers. There is deliberately no schema/config toggle — BCB is special-point interpretation,
# not a selectable analysis. The library owns the rigorous classification and its wire format; we
# persist the serialized points verbatim (single source of truth via `_serialize_border_collision_point`).
function _continuation_border_collision_points(sys::DynamicalSystem,
                                               entries::Vector{WorkbenchBranchEntry},
                                               base_params::Vector{Float64},
                                               cont_config::ContinuationConfig;
                                               log::Union{Nothing, Function}=nothing)
    sets = Dict{String, Any}()
    (sys isa DiscreteMap && !isempty(switching_events(sys))) || return sets
    for entry in entries
        located = Dict{String, Any}[]
        try
            points = _border_collision_points(sys, entry.branch, base_params;
                linked_param_indices=cont_config.linked_param_indices)
            for pt in points
                data = _serialize_border_collision_point(pt)
                try
                    data["scenarioPrediction"] = _serialize_border_scenario_prediction(
                        _border_scenario_predict(pt))
                catch err
                    err isa InterruptException && rethrow()
                    !isnothing(log) && log("WARNING: border-scenario prediction failed for branch $(entry.id): $(sprint(showerror, err))")
                end
                push!(located, data)
            end
        catch err
            err isa InterruptException && rethrow()
            !isnothing(log) && log("WARNING: border-collision detection failed for branch $(entry.id): $(sprint(showerror, err))")
        end
        sets[entry.id] = located
    end
    return sets
end

function _ensure_border_collision_points!(session::WorkbenchSession,
                                          entries::Vector{WorkbenchBranchEntry},
                                          cont_config::ContinuationConfig;
                                          log::Union{Nothing, Function}=nothing)
    (session.system isa DiscreteMap && !isempty(switching_events(session.system))) ||
        return Dict{String, Any}()
    raw_sets = get(session.data, "border_collision_points", nothing)
    sets = raw_sets isa AbstractDict ?
           Dict{String, Any}(String(k) => v for (k, v) in pairs(raw_sets)) :
           Dict{String, Any}()
    pending = [entry for entry in entries if !haskey(sets, entry.id)]
    isempty(pending) && return sets

    merge!(sets, _continuation_border_collision_points(
        session.system,
        pending,
        session.base_params,
        cont_config;
        log=log,
    ))
    session.data["border_collision_points"] = sets
    return sets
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
        recon_calibration=_atlas_recon_calibration_from_run_config(run_config),
        recon_calibration_min_separation=_as_float(get(run_config, "atlasReconCalibrationMinSeparation", 3.0), 3.0),
        recon_calibration_max_periodic_anchors=_as_int(get(run_config, "atlasReconCalibrationMaxPeriodicAnchors", 6), 6),
        recon_calibration_max_aperiodic_anchors=_as_int(get(run_config, "atlasReconCalibrationMaxAperiodicAnchors", 8), 8),
        recon_calibration_transient_multiplier=_as_int(get(run_config, "atlasReconCalibrationTransientMultiplier", 4), 4),
        recon_calibration_newton_tol=_as_float(get(run_config, "atlasReconCalibrationNewtonTol", 1e-8), 1e-8),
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
        # An explicit null must mean "no budget", not a zero-second budget that
        # silently skips every gap-refine/recovery pass after the initial scan.
        time_budget_s=isnothing(get(run_config, "atlasTimeBudget", nothing)) ? nothing :
            _as_float(run_config["atlasTimeBudget"]),
        max_recovery_attempts=_optional_nonnegative_int(get(run_config, "atlasMaxRecoveryAttempts", nothing), "atlasMaxRecoveryAttempts"),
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
    !isnothing(log) && log("[PHASE] Assembling atlas")

    search_min, search_max = if sys isa ContinuousODE
        explicit_min, explicit_max = _explicit_search_bounds(run_config)
        isnothing(explicit_min) ? _derive_search_bounds(sys, atlas_result.brute_force) : (explicit_min, explicit_max)
    else
        _derive_search_bounds(sys, run_config)
    end

    snapshot_id = string(uuid4())
    enrichment_mode = lowercase(_as_string(
        get(run_config, "atlasEnrichmentMode", "background"),
        "background",
    ))
    enrichment_mode in ("background", "eager", "off") || error(
        "Atlas enrichment mode must be background, eager, or off.")
    eager_enrichment = enrichment_mode == "eager"
    eager_enrichment && !isnothing(log) && log("[PHASE] Enriching atlas branches")
    entries = _atlas_branch_entries_for_snapshot(
        atlas_result, snapshot_id, cont_config, sys, base_params;
        solver=solver_obj,
        reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
        abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
        diagnostic_max_points=_branch_diagnostic_max_points(sys, run_config),
        attach_numerics=eager_enrichment,
    )
    snapshot = WorkbenchSnapshot(snapshot_id, "Initial atlas", entries, now(), Dict{String, Any}[])
    map_special_points = eager_enrichment ? _continuation_map_special_points(
            sys,
            entries,
            base_params,
            cont_config,
            run_config;
            solver=solver_obj,
            reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
            abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
            log=log,
        ) : Dict{String, Any}()
    border_collision_points = _continuation_border_collision_points(sys, entries, base_params, cont_config; log=log)
    enrichment = Dict{String, Any}(
        "mode" => enrichment_mode,
        "status" => enrichment_mode == "background" ? "pending" :
                    (enrichment_mode == "eager" ? "complete" : "disabled"),
        "revision" => eager_enrichment ? 1 : 0,
        "branchCount" => length(entries),
        "completedBranchCount" => eager_enrichment ? length(entries) : 0,
        "startedAt" => nothing,
        "completedAt" => eager_enrichment ? string(now()) : nothing,
        "durationMs" => eager_enrichment ? 0.0 : nothing,
        "error" => nothing,
    )
    enrichment_mode == "background" && !isnothing(log) &&
        log("Exact branch diagnostics, map special points, and normal forms will continue as background enrichment after the first display is ready.")
    return Dict(
        "brute_force" => atlas_result.brute_force,
        "atlas_result" => atlas_result,
        "cont_config" => cont_config,
        "search_min" => search_min,
        "search_max" => search_max,
        "periods" => periods,
        "map_special_points" => map_special_points,
        "border_collision_points" => border_collision_points,
        "enrichment" => enrichment,
        "coverage_summary" => atlas_result.coverage_summary,
        "diagnostics" => atlas_result.diagnostics
    ), snapshot
end

function _atlas_enrichment_status(session::WorkbenchSession)
    session.analysis_type == "atlas" || return Dict{String, Any}(
        "mode" => "off",
        "status" => "disabled",
        "revision" => 0,
    )
    return _plain(get(session.data, "enrichment", Dict{String, Any}(
        "mode" => "eager",
        "status" => "complete",
        "revision" => 1,
    )))
end

function _persist_atlas_enrichment_cache!(session::WorkbenchSession; log::Union{Nothing, Function}=nothing)
    target = session.result_file
    isnothing(target) && return nothing
    pending = _cache_write_status(target)
    if !isnothing(pending) && pending.status == :pending
        !isnothing(log) && log("Waiting for the initial cache write before storing atlas enrichment.")
        _wait_for_cache_write(target)
    end
    payload = _workbench_result_payload(session, target)
    generation = _register_cache_write(target, session.id)
    started_ns = time_ns()
    try
        size = _write_workbench_result_payload_atomic(payload, target)
        _complete_cache_write(target, generation; file_size=size)
        !isnothing(log) && log(
            "Atlas enrichment cache update complete in $(round((time_ns() - started_ns) / 1.0e6, digits=2)) ms: stored $(size) bytes.")
    catch err
        bt = catch_backtrace()
        message = sprint(io -> showerror(io, err, bt))
        _complete_cache_write(target, generation; error_msg=message)
        !isnothing(log) && log("Atlas enrichment cache update failed: $message")
    end
    return nothing
end

function _start_atlas_enrichment!(session::WorkbenchSession)
    session.analysis_type == "atlas" || return false
    should_start = lock(_WORKBENCH_LOCK) do
        status = get(session.data, "enrichment", nothing)
        status isa AbstractDict || return false
        get(status, "mode", "") == "background" || return false
        get(status, "status", "") == "pending" || return false
        status["status"] = "running"
        status["startedAt"] = string(now())
        status["error"] = nothing
        true
    end
    should_start || return false

    Threads.@spawn begin
        started_ns = time_ns()
        log = isnothing(session.log_file) ? nothing : _workbench_logger(session.log_file)
        isnothing(log) || log("[PHASE] Enriching atlas branches")
        entries = isnothing(session.current_snapshot) ?
            WorkbenchBranchEntry[] : copy(session.current_snapshot.branches)
        cont_config = session.data["cont_config"]
        solver = session.system isa ContinuousODE ? _session_solver(session) : nothing
        reltol = _session_reltol(session)
        abstol = _session_abstol(session)
        diagnostic_max_points = _branch_diagnostic_max_points(session.system, session.run_config)
        completed = Threads.Atomic{Int}(0)

        tasks = map(entries) do entry
            Threads.@spawn begin
                numerics = try
                    _branch_numerical_diagnostics(
                        session.system,
                        entry.branch,
                        session.base_params;
                        linked_param_indices=cont_config.linked_param_indices,
                        diagnostic_max_points=diagnostic_max_points,
                        solver=solver,
                        reltol=reltol,
                        abstol=abstol,
                        ode_jacobian_method=cont_config.ode_jacobian_method,
                    )
                catch err
                    err isa InterruptException && rethrow()
                    Dict{String, Any}(
                        "version" => 1,
                        "status" => "failed",
                        "warnings" => [
                            "branch numerical diagnostics failed: $(_continuation_error_message(err))",
                        ],
                        "pointCount" => length(_branch_points(entry.branch)),
                        "evaluatedPointCount" => 0,
                        "sampled" => false,
                        "evaluatedIndices" => Int[],
                        "odeJacobianMethod" => string(cont_config.ode_jacobian_method),
                    )
                end
                special_sets = _continuation_map_special_points(
                    session.system,
                    [entry],
                    session.base_params,
                    cont_config,
                    session.run_config;
                    solver=solver,
                    reltol=reltol,
                    abstol=abstol,
                    log=log,
                )
                count = Threads.atomic_add!(completed, 1) + 1
                isnothing(log) || log(
                    "Atlas enrichment completed branch $count/$(length(entries)) (P$(entry.branch.period)).")
                return (
                    id=entry.id,
                    numerics=numerics,
                    special_points=get(special_sets, entry.id, Dict{String, Any}[]),
                )
            end
        end

        try
            results = fetch.(tasks)
            lock(_WORKBENCH_LOCK) do
                entry_by_id = Dict(entry.id => entry for entry in entries)
                special_sets = Dict{String, Any}()
                failed_count = 0
                for result in results
                    entry = entry_by_id[result.id]
                    diagnostics = _jsonish_dict(get(
                        entry.metadata,
                        "diagnostics",
                        _branch_diagnostics(entry.branch, cont_config),
                    ))
                    diagnostics["numerics"] = result.numerics
                    entry.metadata["diagnostics"] = diagnostics
                    special_sets[result.id] = result.special_points
                    get(result.numerics, "status", "failed") == "failed" && (failed_count += 1)
                end
                session.data["map_special_points"] = special_sets
                status = session.data["enrichment"]
                status["status"] = failed_count == 0 ? "complete" : "partial"
                status["revision"] = _as_int(get(status, "revision", 0), 0) + 1
                status["completedBranchCount"] = length(results)
                status["completedAt"] = string(now())
                status["durationMs"] = (time_ns() - started_ns) / 1.0e6
                status["error"] = failed_count == 0 ? nothing :
                    "$failed_count branch diagnostic computation(s) failed."
            end
            _invalidate_workbench_display_cache!(session)
            try
                refreshed_plot = _plot_payload(session)
                _store_workbench_display_cache!(session, refreshed_plot)
            catch err
                isnothing(log) || log(
                    "Atlas enrichment display cache update failed: $(sprint(showerror, err))")
            end
            isnothing(log) || log(
                "Atlas enrichment complete in $(round((time_ns() - started_ns) / 1.0e6, digits=2)) ms.")
            _persist_atlas_enrichment_cache!(session; log=log)
        catch err
            bt = catch_backtrace()
            message = sprint(io -> showerror(io, err, bt))
            lock(_WORKBENCH_LOCK) do
                status = session.data["enrichment"]
                status["status"] = "failed"
                status["completedBranchCount"] = completed[]
                status["completedAt"] = string(now())
                status["durationMs"] = (time_ns() - started_ns) / 1.0e6
                status["error"] = message
            end
            isnothing(log) || log("Atlas enrichment failed: $message")
        end
    end
    return true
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
    initial_point = _workbench_initial_point_override(sys, run_config)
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
            initial_point=initial_point,
            solver=solver,
            reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
            abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8)
        )
    else
        lyapunov_diagram(sys, cfg; initial_point=initial_point)
    end
    !isnothing(log) && log("Lyapunov analysis complete: $(length(result.params)) samples in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("lyapunov_diagram" => result), nothing
end

# Full Lyapunov spectrum (Benettin/QR) at the single fixed analysis-parameter point. Unlike the
# largest-exponent diagram this does not sweep a parameter; it reports the whole spectrum plus each
# exponent's finite-time convergence toward its reported value.
function _run_lyapunov_spectrum_analysis(sys::DynamicalSystem,
                                         base_params::Vector{Float64},
                                         run_config::Dict{String, Any};
                                         log::Union{Nothing, Function}=nothing)
    raw_cutoff = get(run_config, "lyapSpectrumDivergenceCutoff", nothing)
    divergence_cutoff = if isnothing(raw_cutoff)
        Inf
    else
        parsed = _as_float(raw_cutoff, Inf)
        isfinite(parsed) && parsed > 0.0 ? parsed : Inf
    end
    cfg = LyapunovSpectrumConfig(
        k=_as_int(get(run_config, "lyapSpectrumK", 0), 0),
        transient=_as_int(get(run_config, "lyapSpectrumTransient", 200), 200),
        steps=_as_int(get(run_config, "lyapSpectrumSteps", 2000), 2000),
        renorm_dt=_as_float(get(run_config, "lyapSpectrumRenormDt", 0.5), 0.5),
        divergence_cutoff=divergence_cutoff
    )
    initial_point = _workbench_initial_point_override(sys, run_config)
    !isnothing(log) && log("Lyapunov spectrum started: k=$(cfg.k == 0 ? "full ($(state_dim(sys)))" : cfg.k), transient=$(cfg.transient), steps=$(cfg.steps)")
    started_ns = time_ns()
    result = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        lyapunov_spectrum(
            sys,
            cfg;
            params=copy(base_params),
            initial_point=copy(initial_point),
            solver=solver,
            reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
            abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8)
        )
    else
        lyapunov_spectrum(sys, cfg; params=copy(base_params), initial_point=copy(initial_point))
    end
    !isnothing(log) && log("Lyapunov spectrum complete: status=$(result.estimation_status), exponents=$(round.(result.exponents; digits=5)) in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("lyapunov_spectrum" => result), nothing
end

# Collocation-based periodic-orbit continuation: continue the whole time-parameterized orbit and its
# period as a boundary-value problem (an alternative to the default return-map shooting). The
# `OrbitBranchResult` carries BifurcationKit collocation objects that don't serialize, so everything
# the plot/session needs is extracted here into plain arrays via the public orbit accessors — the
# session then holds no BifurcationKit internals (payload/serialization stay JSON-plain).
function _collocation_analysis_source(sys::ContinuousODE,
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
        param_index=param_index,
        linked_param_indices=linked_param_indices,
        a=_as_float(get(run_config, "palcAggressiveness", 0.5), 0.5),
        ode_jacobian_method=_ode_jacobian_method_from_run_config(run_config)
    )
    cfg = CollocationConfig(
        continuation=cont_config,
        ntst=_as_int(get(run_config, "collocationNtst", 40), 40),
        m=_as_int(get(run_config, "collocationDegree", 4), 4),
        mesh_adapt=_as_bool(get(run_config, "collocationMeshAdapt", false), false),
        newton_max_iter=_as_int(get(run_config, "collocationNewtonMaxIter", 30), 30),
        settle_time=_as_float(get(run_config, "collocationSettleTime", 200.0), 200.0),
        seed_span_factor=_as_float(get(run_config, "collocationSeedSpan", 1.3), 1.3),
        optimal_period=_as_bool(get(run_config, "collocationOptimalPeriod", true), true),
        bothside=_as_bool(get(run_config, "collocationBothside", true), true)
    )
    period = max(1, _as_int(get(run_config, "collocationPeriod", 1), 1))
    state_index = clamp(_as_int(get(run_config, "collocationStateIndex", 1), 1), 1, sys.dim)
    solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
    reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
    abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
    !isnothing(log) && log("Collocation continuation started: period=$(period), param=$(String(sys.param_names[param_index])), range=[$(cont_config.p_min), $(cont_config.p_max)], ntst=$(cfg.ntst), degree=$(cfg.m)")
    started_ns = time_ns()
    result = continuation_orbit_collocation(sys, cfg; period=period, params=copy(base_params),
        initial_point=copy(initial_point), solver=solver, reltol=reltol, abstol=abstol)
    return (
        result=result,
        config=cfg,
        state_index=state_index,
        solver=solver,
        reltol=reltol,
        abstol=abstol,
        started_ns=started_ns,
    )
end

function _run_collocation_analysis(sys::ContinuousODE,
                                   base_params::Vector{Float64},
                                   run_config::Dict{String, Any};
                                   log::Union{Nothing, Function}=nothing)
    source = _collocation_analysis_source(sys, base_params, run_config; log=log)
    result = source.result
    orbit_data = _orbit_branch_payload(result, sys, source.state_index;
        min_crossing_time=_workbench_min_crossing_time(run_config), solver=source.solver,
        reltol=source.reltol, abstol=source.abstol, log=log)
    !isnothing(log) && log("Collocation continuation complete: $(orbit_data["count"]) orbit(s) in $(((time_ns() - source.started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict("orbit_branch" => orbit_data), nothing
end

function _run_homoclinic_analysis(sys::ContinuousODE,
                                  base_params::Vector{Float64},
                                  run_config::Dict{String, Any},
                                  source;
                                  log::Union{Nothing, Function}=nothing)
    primary_index = source.primary_param_index
    connection_kind = get(source, :connection_kind, :homoclinic)
    secondary_name = Symbol(_as_string(
        get(run_config, "homoclinicParam", ""),
        "",
    ))
    secondary_index = findfirst(==(secondary_name), sys.param_names)
    isnothing(secondary_index) && throw(ArgumentError(
        "Choose a valid second parameter for homoclinic continuation."))
    secondary_index == primary_index && throw(ArgumentError(
        "The homoclinic second parameter must differ from the collocation source parameter."))

    hom_continuation = ContinuationConfig(
        p_min=_as_float(get(run_config, "homoclinicMin", 0.0), 0.0),
        p_max=_as_float(get(run_config, "homoclinicMax", 1.0), 1.0),
        ds=_as_float(get(run_config, "homoclinicDs", 0.005), 0.005),
        dsmax=_as_float(get(run_config, "homoclinicDsmax", 0.02), 0.02),
        dsmin=_as_float(get(run_config, "homoclinicDsmin", 1e-7), 1e-7),
        max_steps=_as_int(get(run_config, "homoclinicMaxSteps", 100), 100),
        newton_tol=_as_float(get(run_config, "homoclinicNewtonTol", 1e-9), 1e-9),
        newton_max_iter=_as_int(get(run_config, "homoclinicNewtonMaxIter", 30), 30),
        detect_bifurcation=0,
        param_index=secondary_index,
        a=_as_float(get(run_config, "palcAggressiveness", 0.5), 0.5),
    )
    config = _connecting_orbit_config(
        continuation=hom_continuation,
        kind=connection_kind,
        epsilon_start=_as_float(get(run_config, "homoclinicEpsilonStart", nothing), NaN),
        epsilon_end=_as_float(get(run_config, "homoclinicEpsilonEnd", nothing), NaN),
        max_return_time=_as_float(get(run_config, "homoclinicMaxReturnTime", 100.0), 100.0),
        projector_refresh=_as_int(get(run_config, "homoclinicProjectorRefresh", 1), 1),
        detect_events=_as_bool(get(run_config, "homoclinicDetectEvents", true), true),
        test_orbit_flip=_as_bool(get(run_config, "homoclinicTestOrbitFlip", true), true),
        test_inclination_flip=_as_bool(get(run_config, "homoclinicTestInclinationFlip", true), true),
        orbit_save_stride=_as_int(get(run_config, "homoclinicOrbitStride", 10), 10),
        max_saved_orbits=_as_int(get(run_config, "homoclinicMaxSavedOrbits", 25), 25),
        bothside=_as_bool(get(run_config, "homoclinicBothside", true), true),
    )
    seed_params = copy(base_params)
    seed_params[primary_index] = source.primary_param
    result = if connection_kind === :cycle_connection
        target = source.target
        seed_params[primary_index] = 0.5 * (source.primary_param + target.primary_param)
        seed_cfg = _cycle_connection_seed_config(
            source_phase_samples=_as_int(get(run_config, "cycleSeedSourcePhases", 24), 24),
            target_phase_samples=_as_int(get(run_config, "cycleSeedTargetPhases", 24), 24),
            perturbation=_as_float(get(run_config, "cycleSeedPerturbation", 1e-3), 1e-3),
            max_time=_as_float(get(run_config, "cycleSeedMaxTime", min(config.max_return_time, 100.0)), min(config.max_return_time, 100.0)),
            min_time=_as_float(get(run_config, "cycleSeedMinTime", 1e-3), 1e-3),
            sample_count=_as_int(get(run_config, "cycleSeedSamples", 1200), 1200),
            distance_tolerance=_as_float(get(run_config, "cycleSeedDistanceTolerance", 5e-2), 5e-2),
            max_directions=_as_int(get(run_config, "cycleSeedMaxDirections", 4), 4),
        )
        !isnothing(log) && log(
            "Cycle-connection continuation started: sourceSession=$(source.source_session_id), " *
            "targetSession=$(source.target_session_id), locus=$(String(secondary_name)), " *
            "range=[$(hom_continuation.p_min), $(hom_continuation.p_max)], automatic seed search")
        _cycle_connection_continuation(
            sys,
            config;
            primary_param_index=primary_index,
            source_cycle_states=source.states,
            source_cycle_period=last(source.t) - first(source.t),
            target_cycle_states=target.states,
            target_cycle_period=last(target.t) - first(target.t),
            base_params=seed_params,
            seed_config=seed_cfg,
            provenance="two-collocation-session-seed",
        )
    else
        !isnothing(log) && log(
            "Homoclinic continuation started: source=$(String(sys.param_names[primary_index])), " *
            "locus=$(String(secondary_name)), range=[$(hom_continuation.p_min), $(hom_continuation.p_max)], " *
            "collocationSession=$(source.source_session_id), sourceReturnTime=$(round(source.return_time; digits=6))")
        _homoclinic_orbit_continuation(
            sys,
            config;
            primary_param_index=primary_index,
            orbit_guess=source.states,
            truncation_time=last(source.t) - first(source.t),
            base_params=seed_params,
            source_period=source.orbit_period,
            source_index=source.branch_index,
            provenance="collocation-session-seed",
        )
    end
    wire = _serialize_homoclinic_branch_result(result)
    !isnothing(log) && log(
        "Connecting-orbit continuation complete: $(length(result.primary_values)) locus samples, " *
        "$(length(result.orbits)) stored trajectories")
    return Dict(
        "homoclinic_branch" => wire,
        "source_session_id" => source.source_session_id,
    ), nothing
end

# Extract a plain, JSON-ready summary of a continued periodic-orbit branch: per-orbit continuation
# parameter, period, peak-to-peak amplitude of the chosen state, and stability (return-map monodromy
# — the same corrected criterion the shooting branches use). Stability is coded 1 (stable),
# 0 (unstable), -1 (indeterminate) so a single failed monodromy solve never sinks the whole run.
function _orbit_branch_payload(result::OrbitBranchResult, sys::ContinuousODE, state_index::Int;
                               min_crossing_time::Float64=1e-6, solver=nothing,
                               reltol::Float64=1e-9, abstol::Float64=1e-9,
                               log::Union{Nothing, Function}=nothing)
    params = orbit_branch_parameters(result)
    periods = orbit_branch_periods(result)
    amplitude = orbit_branch_amplitude(result; state_index=state_index)
    n = length(params)
    n > 0 || error("Collocation continuation returned no periodic orbits.")
    seed_index = argmax(periods)
    seed_t, seed_states = orbit_branch_orbit(result, seed_index)
    stability_code = fill(-1, n)
    for i in 1:n
        try
            stable, _ = orbit_branch_stability(result, sys, i;
                ode_jacobian_method=:variational,
                solver=solver, reltol=reltol, abstol=abstol, min_crossing_time=min_crossing_time)
            stability_code[i] = stable ? 1 : 0
        catch err
            err isa InterruptException && rethrow()
            !isnothing(log) && log("WARNING: orbit stability failed at point $(i): $(sprint(showerror, err))")
        end
    end
    return Dict{String, Any}(
        "count" => n,
        "params" => collect(Float64, params),
        "periods" => collect(Float64, periods),
        "amplitude" => collect(Float64, amplitude),
        "stabilityCode" => stability_code,
        "stateIndex" => state_index,
        "paramName" => String(result.param_name),
        "orbitPeriod" => result.period,
        "method" => String(result.method),
        "connectingOrbitSeed" => Dict(
            "branchIndex" => seed_index,
            "primaryParamIndex" => result.param_index,
            "primaryParam" => Float64(params[seed_index]),
            "orbitPeriod" => result.period,
            "returnTime" => Float64(last(seed_t) - first(seed_t)),
            "t" => collect(Float64, seed_t),
            "states" => [collect(Float64, row) for row in eachrow(seed_states)],
        ),
    )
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
    lyapunov_method = _workbench_lyapunov_method(run_config)
    # Explicit GPU backend + two_trajectory is unsupported by the library on ContinuousODE.
    # Surface a clear message rather than letting the library error bubble up unlabeled.
    if sys isa ContinuousODE && lyapunov_method === :two_trajectory
        backend_str = _workbench_compute_backend_key(run_config, "auto")
        if backend_str != "cpu" && backend_str != "auto"
            error("The two-trajectory estimator is CPU-only for continuous systems. " *
                  "Set Compute backend to CPU or Auto, or switch the estimator to Variational transverse.")
        end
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
        lyapunov_method=lyapunov_method,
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
            backend=_workbench_compute_backend(run_config),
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
        _grid_cached_lyapunov_field(sys, cfg, cache_spec; initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point), backend=_workbench_compute_backend(run_config), log=log)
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

    # `computeBackend` is not offered for codim2_curves (it applies only to `bifurcation_map` /
    # `basins` / discrete `lyapunov_field`); `_run_workbench_analysis` already normalizes a leftover
    # explicit vendor pick from a prior map/basins run on the same config back to "cpu" before
    # dispatching here (see `_workbench_normalize_compute_backend`), so the shared map runner below
    # never sees a value this analysis never offered.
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
        threaded=_as_bool(get(run_config, "threaded", false), false),
        engine=Symbol(_as_string(get(run_config, "codim2Engine", "slice_tracking"), "slice_tracking")),
        curve_diagnostics=_as_bool(get(run_config, "codim2CurveDiagnostics", true), true)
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

    # Detect organising points along each defining-system locus.
    # Slice-tracking curves are not supported by codim2_special_points and receive an empty list.
    special_points_per_curve = [Codim2SpecialPoint[] for _ in 1:length(curves)]
    sp_detected = 0
    for (i, curve) in enumerate(curves)
        (curve isa Codim2ContinuationResult && curve.engine === :defining_system) || continue
        cont_kw = if sys isa ContinuousODE
            s = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
            (solver=s,
             reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
             abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8))
        else
            NamedTuple()
        end
        pts = _codim2_special_points(sys, curve;
            base_params=copy(base_params),
            param_index=a_index,
            second_param_index=b_index,
            linked_param_indices=copy(a_linked),
            second_linked_param_indices=copy(b_linked),
            cont_kw...
        )
        special_points_per_curve[i] = pts
        sp_detected += length(pts)
    end
    diagnostics["specialPointCount"] = sp_detected
    !isnothing(log) && sp_detected > 0 &&
        log("Codim-2 organising points: $(sp_detected) detected across $(length(curves)) locus curve(s)")

    return Dict(
        "bifurcation_map" => map_result,
        "codim2_curves" => curves,
        "codim2_special_points" => special_points_per_curve,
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
    result, diagnostics = _grid_cached_basins(sys, cfg, cache_spec; backend=_workbench_compute_backend(run_config), log=log)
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
    result, diagnostics = _grid_cached_basins(sys, cfg, cache_spec; solver=solver, reltol=reltol, abstol=abstol, backend=_workbench_compute_backend(run_config), log=log)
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
        min_crossing_time=_workbench_min_crossing_time(run_config)
    )
    sampling_mode = _as_string(get(run_config, "mapSamplingMode", "uniform"), "uniform")
    if sampling_mode == "adaptive"
        return _run_adaptive_bifurcation_map(sys, system_key, system_options, import_source,
                                              base_params, run_config, cfg,
                                              a_index, a_linked, b_index, b_linked,
                                              map_initial_point; log=log)
    end
    start_neighbor_diag = _map_neighbor_seed_diagnostics(cfg; na=cfg.a_steps + 1, nb=cfg.b_steps + 1)
    compute_backend = _workbench_compute_backend(run_config)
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
            log("2D bifurcation map started: axes=($(_axis_sweep_label(sys, a_index, a_linked)), $(_axis_sweep_label(sys, b_index, b_linked))), grid=$(cfg.a_steps + 1)x$(cfg.b_steps + 1), max_period=$(cfg.max_period), seed_mode=$(_map_seed_mode(cfg)), multistability_seeds=$(1 + length(cfg.multistability_initial_points)), lyapunov=$(_map_lyapunov_enabled(cfg)), lyapunov_iterations=$(_map_lyapunov_iterations(cfg)), full_transient=$(_map_transient_budget(cfg)), neighbor_transient=$(repr(_map_effective_neighbor_transient(cfg))), tile_size=$(repr(tile_size)), tile_count=$(get(start_neighbor_diag, "tileCount", 0)), divergence_cutoff=$(divergence_cutoff), grid_cache=$(grid_cache_state), grid_cache_disabled_reason=$(disabled_reason)")
        end
        _grid_cached_bifurcation_map(sys, cfg, cache_spec;
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
            solver=solver,
            reltol=reltol,
            abstol=abstol,
            backend=compute_backend,
            log=log
        )
    else
        cache_spec = _bifurcation_map_grid_cache_spec(sys, system_key, system_options, import_source, base_params, cfg; run_config=run_config, initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point))
        if !isnothing(log)
            grid_cache_state = cache_spec["enabled"] ? "enabled" : "disabled"
            disabled_reason = get(cache_spec, "disabledReason", nothing)
            divergence_cutoff = isfinite(cfg.divergence_cutoff) ? string(cfg.divergence_cutoff) : "disabled"
            tile_size = (get(start_neighbor_diag, "tileSizeA", nothing), get(start_neighbor_diag, "tileSizeB", nothing))
            log("2D bifurcation map started: axes=($(_axis_sweep_label(sys, a_index, a_linked)), $(_axis_sweep_label(sys, b_index, b_linked))), grid=$(cfg.a_steps + 1)x$(cfg.b_steps + 1), max_period=$(cfg.max_period), seed_mode=$(_map_seed_mode(cfg)), multistability_seeds=$(1 + length(cfg.multistability_initial_points)), lyapunov=$(_map_lyapunov_enabled(cfg)), lyapunov_iterations=$(_map_lyapunov_iterations(cfg)), full_transient=$(_map_transient_budget(cfg)), neighbor_transient=$(repr(_map_effective_neighbor_transient(cfg))), tile_size=$(repr(tile_size)), tile_count=$(get(start_neighbor_diag, "tileCount", 0)), divergence_cutoff=$(divergence_cutoff), grid_cache=$(grid_cache_state), grid_cache_disabled_reason=$(disabled_reason)")
        end
        _grid_cached_bifurcation_map(sys, cfg, cache_spec; initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point), backend=compute_backend, log=log)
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
    return Dict("bifurcation_map" => result, "diagnostics" => payload_diagnostics), nothing
end

# Adaptive operating-map path — called from _run_bifurcation_map_analysis when mapSamplingMode=adaptive.
# The coarse BifurcationMapConfig is built by the caller (always reuse_neighbor_seeds=false).
# Adaptive refines regime boundaries via quadtree subdivision up to total_budget evaluations.
# The coarse grid cache hook is used if the grid cache is enabled and a prior coarse run exists:
# loading pre-computed cells avoids re-evaluating the coarse grid.
# After completion the full AdaptiveMapResult is stored under "adaptive_map"; the coarse
# BifurcationMapResult is also placed under "bifurcation_map" so downstream analyses
# (tolerance/regime boundary) continue to operate on the uniform coarse grid honestly.
function _run_adaptive_bifurcation_map(sys::DynamicalSystem,
                                        system_key::AbstractString,
                                        system_options::AbstractDict{<:AbstractString, <:Any},
                                        import_source::AbstractDict{<:AbstractString, <:Any},
                                        base_params::Vector{Float64},
                                        run_config::Dict{String, Any},
                                        coarse_cfg::BifurcationMapConfig,
                                        a_index::Int,
                                        a_linked::Vector{Int},
                                        b_index::Int,
                                        b_linked::Vector{Int},
                                        map_initial_point;
                                        log::Union{Nothing, Function}=nothing)
    na = coarse_cfg.a_steps + 1
    nb = coarse_cfg.b_steps + 1
    raw_budget = get(run_config, "mapAdaptiveTotalBudget", nothing)
    default_budget = max(4 * na * nb, 1024)
    total_budget = if isnothing(raw_budget)
        default_budget
    else
        v = _as_int(raw_budget, default_budget)
        v < 1 ? default_budget : v
    end
    total_budget >= na * nb || error("mapAdaptiveTotalBudget ($(total_budget)) must be at least (A steps+1)×(B steps+1) = $(na * nb). Increase the budget or reduce the coarse grid.")
    max_depth_raw = get(run_config, "mapAdaptiveMaxDepth", 4)
    max_depth = something(_optional_nonnegative_int(max_depth_raw, "mapAdaptiveMaxDepth"), 4)
    max_depth >= 0 || error("mapAdaptiveMaxDepth must be >= 0.")
    raw_min_conf = get(run_config, "mapAdaptiveMinConfidence", nothing)
    min_confidence = isnothing(raw_min_conf) ? 0.0 : _as_float(raw_min_conf, NaN)
    isfinite(min_confidence) && 0.0 <= min_confidence <= 1.0 ||
        error("mapAdaptiveMinConfidence must be a finite number in [0, 1].")
    raw_conf_delta = get(run_config, "mapAdaptiveConfidenceDelta", nothing)
    confidence_delta = isnothing(raw_conf_delta) ? 0.0 : _as_float(raw_conf_delta, NaN)
    isfinite(confidence_delta) && 0.0 <= confidence_delta <= 1.0 ||
        error("mapAdaptiveConfidenceDelta must be a finite number in [0, 1].")
    adaptive_cfg = AdaptiveMapConfig(
        total_budget=total_budget,
        max_depth=max_depth,
        refine_on_period_disagreement=true,
        refine_on_status_disagreement=true,
        min_confidence=min_confidence,
        confidence_delta=confidence_delta
    )
    compute_backend = _workbench_compute_backend(run_config)
    # Try to load coarse cells from the existing grid cache to skip re-evaluation of the coarse grid.
    coarse_cells = nothing
    grid_cache_enabled = false
    cache_spec = nothing
    coarse_cache_reused = 0
    coarse_cache_source = nothing
    cache_spec = _bifurcation_map_grid_cache_spec(
        sys, system_key, system_options, import_source, base_params, coarse_cfg;
        run_config=run_config,
        initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
        solver=sys isa ContinuousODE ? _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params) : nothing,
        reltol=sys isa ContinuousODE ? _as_float(get(run_config, "reltol", 1e-8), 1e-8) : nothing,
        abstol=sys isa ContinuousODE ? _as_float(get(run_config, "abstol", 1e-8), 1e-8) : nothing
    )
    grid_cache_enabled = _as_bool(get(cache_spec, "enabled", false), false)
    if grid_cache_enabled
        coarse_cells = MapCellGrid(na, nb; lyapunov=_map_lyapunov_enabled(coarse_cfg))
        cached_entry = _select_grid_cache_entry(cache_spec; log=log)
        if !isnothing(cached_entry)
            ly = coarse_cells.lyapunov
            coarse_cache_reused = _apply_grid_cache_entry!(
                coarse_cells.periodicity,
                coarse_cells.known,
                cached_entry;
                status_codes=coarse_cells.status_codes,
                closure_errors=coarse_cells.closure_errors,
                closure_candidate_periods=coarse_cells.closure_candidate_periods,
                observed_points=coarse_cells.observed_points,
                closure_confidence=coarse_cells.closure_confidence,
                lyapunov_exponents=isnothing(ly) ? nothing : ly.exponents,
                lyapunov_status_codes=isnothing(ly) ? nothing : ly.status_codes,
                lyapunov_estimation_status_codes=isnothing(ly) ? nothing : ly.estimation_status_codes,
                lyapunov_sample_counts=isnothing(ly) ? nothing : ly.sample_counts
            )
            coarse_cache_source = cached_entry["file"]
        end
    end
    started_ns = time_ns()
    if !isnothing(log)
        divergence_cutoff = isfinite(coarse_cfg.divergence_cutoff) ? string(coarse_cfg.divergence_cutoff) : "disabled"
        log("Adaptive 2D map started: axes=($(_axis_sweep_label(sys, a_index, a_linked)), $(_axis_sweep_label(sys, b_index, b_linked))), coarse_grid=$(na)x$(nb), max_period=$(coarse_cfg.max_period), total_budget=$(total_budget), max_depth=$(max_depth), min_confidence=$(min_confidence), confidence_delta=$(confidence_delta), divergence_cutoff=$(divergence_cutoff), coarse_cache_hit=$(!isnothing(coarse_cache_source))")
    end
    adaptive_result = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
        abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
        _adaptive_bifurcation_map(sys, coarse_cfg, adaptive_cfg;
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
            cells=coarse_cells,
            backend=compute_backend,
            solver=solver,
            reltol=reltol,
            abstol=abstol
        )
    else
        _adaptive_bifurcation_map(sys, coarse_cfg, adaptive_cfg;
            initial_point=isnothing(map_initial_point) ? nothing : copy(map_initial_point),
            cells=coarse_cells,
            backend=compute_backend
        )
    end
    _check_workbench_abort()
    coarse_cache_stored = nothing
    coarse_cache_computed = na * nb - coarse_cache_reused
    if grid_cache_enabled
        coarse_cache_stored = cache_spec["targetFile"]
        same_file = !isnothing(coarse_cache_source) &&
            normpath(String(coarse_cache_source)) == normpath(String(coarse_cache_stored))
        if coarse_cache_computed > 0 || !same_file || !isfile(String(coarse_cache_stored))
            requested_grid = cache_spec["requestedGrid"]
            a_vals, b_vals = _grid_cache_values(requested_grid)
            ly = coarse_cells.lyapunov
            _store_grid_cache(
                coarse_cache_stored,
                cache_spec["familyMetadata"],
                requested_grid,
                a_vals,
                b_vals,
                coarse_cells.periodicity,
                coarse_cells.known;
                status_codes=coarse_cells.status_codes,
                closure_errors=coarse_cells.closure_errors,
                closure_candidate_periods=coarse_cells.closure_candidate_periods,
                observed_points=coarse_cells.observed_points,
                closure_confidence=coarse_cells.closure_confidence,
                lyapunov_exponents=isnothing(ly) ? nothing : ly.exponents,
                lyapunov_status_codes=isnothing(ly) ? nothing : ly.status_codes,
                lyapunov_estimation_status_codes=isnothing(ly) ? nothing : ly.estimation_status_codes,
                lyapunov_sample_counts=isnothing(ly) ? nothing : ly.sample_counts
            )
        end
    end
    summary = _adaptive_map_summary(adaptive_result)
    if !isnothing(log)
        elapsed_ms = round((time_ns() - started_ns) / 1.0e6, digits=1)
        log("Adaptive 2D map complete in $(elapsed_ms) ms: budget_used=$(summary.budget_used)/$(summary.total_budget), coarse=$(summary.coarse_evaluations), refinement=$(summary.refinement_evaluations), leaf_cells=$(summary.leaf_cell_count), segments=$(summary.boundary_segment_count), max_depth_reached=$(summary.max_depth_reached), budget_exhausted=$(summary.budget_exhausted), uninspected=$(summary.uninspected_cell_count)")
    end
    return Dict(
        "adaptive_map" => adaptive_result,
        "bifurcation_map" => adaptive_result.coarse_result,
        "diagnostics" => Dict{String, Any}(
            "adaptiveSummary" => Dict{String, Any}(
                "budgetUsed"          => summary.budget_used,
                "totalBudget"         => summary.total_budget,
                "coarseEvaluations"   => summary.coarse_evaluations,
                "refinementEvals"     => summary.refinement_evaluations,
                "budgetExhausted"     => summary.budget_exhausted,
                "uninspectedCells"    => summary.uninspected_cell_count,
                "maxDepthReached"     => summary.max_depth_reached,
                "maxDepthAllowed"     => summary.max_depth_allowed,
                "flaggedCells"        => summary.flagged_cells,
                "splitCells"          => summary.split_cells,
                "leafCells"           => summary.leaf_cell_count,
                "boundarySegments"    => summary.boundary_segment_count,
                "resolvedSegments"    => summary.resolved_segments,
                "ambiguousSegments"   => summary.ambiguous_segments,
                "multiRegionSegments" => summary.multi_region_segments
            ),
            "coarseGridCache" => _grid_cache_diagnostics(
                cache_spec;
                source_file=coarse_cache_source,
                stored_file=coarse_cache_stored,
                reused_cells=coarse_cache_reused,
                computed_cells=coarse_cache_computed
            )
        )
    ), nothing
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

# Robust-chaos certificate: constructs the three nested configs required by RobustChaosConfig and
# calls the library evidence kernel. The analysis is render-only — its retained atlas snapshot is
# exposed as a read-only evidence view, never as a manual-refinement session.
# The atlas inside the certificate runs with cache_enabled=false (its intermediate result is not
# separately cached outside the certificate artifact) and reseed disabled (the brute-force scan that
# seeds the atlas must match the Lyapunov scan exactly, so we never extend it).
#
# When `run_config["rcSourceSessionId"]` is set (populated by `buildCertifyRunConfig` for atlas
# and lyapunov_diagram source sessions), the runner attempts to reuse the source session's result
# for the corresponding certificate layer.  Reuse requires conservative compatibility checks and
# always falls back gracefully — a missing or incompatible source never fails the certificate run.
function _robust_chaos_string_list(config::AbstractDict, key::AbstractString)
    raw = get(config, key, String[])
    raw isa AbstractVector || return String[]
    return sort(String.(raw))
end

# Builds a RobustChaosConfig from merged run_config and base_params. Used by both
# _run_robust_chaos_analysis and _run_chaos_design_analysis so the operating-band
# certificate settings stay consistent.
function _build_robust_chaos_config(
    sys::DynamicalSystem,
    base_params::Vector{Float64},
    run_config::Dict{String, Any},
    param_index::Int,
    linked_param_indices::Vector{Int},
    param_min::Float64,
    param_max::Float64,
)
    lyap_cfg = LyapunovConfig(
        param_min=param_min,
        param_max=param_max,
        param_steps=_as_int(get(run_config, "lyapunovSteps", 80), 80),
        param_index=param_index,
        linked_param_indices=linked_param_indices,
        fixed_params=copy(base_params),
        transient=_as_int(get(run_config, "lyapunovTransient", 180), 180),
        iterations=_as_int(get(run_config, "lyapunovIterations", 240), 240),
        perturbation=_as_float(get(run_config, "lyapunovPerturbation", 1e-8), 1e-8),
        neutral_tolerance=_as_float(get(run_config, "lyapunovNeutralTolerance", 1e-3), 1e-3),
        divergence_cutoff=(
            haskey(run_config, "lyapunovDivergenceCutoff") &&
            !isnothing(run_config["lyapunovDivergenceCutoff"])
        ) ? _as_float(run_config["lyapunovDivergenceCutoff"], Inf) : Inf,
        min_crossing_time=_workbench_min_crossing_time(run_config)
    )

    bf_steps = _as_int(get(run_config, "bfSteps", 80), 80)
    bf_config = BruteForceConfig(
        param_min=param_min,
        param_max=param_max,
        param_steps=bf_steps,
        iterations=_as_int(get(run_config, "bfIterations", 260), 260),
        transient=_as_int(get(run_config, "bfTransient", 200), 200),
        param_index=param_index,
        fixed_params=copy(base_params),
        linked_param_indices=linked_param_indices
    )
    cont_config = ContinuationConfig(
        p_min=param_min,
        p_max=param_max,
        ds=_as_float(get(run_config, "ds", 0.01), 0.01),
        dsmax=_as_float(get(run_config, "dsmax", 0.05), 0.05),
        dsmin=_as_float(get(run_config, "dsmin", 1e-6), 1e-6),
        max_steps=_as_int(get(run_config, "maxSteps", 600), 600),
        newton_tol=_as_float(get(run_config, "newtonTol", 1e-8), 1e-8),
        newton_max_iter=_as_int(get(run_config, "newtonMaxIter", 30), 30),
        detect_bifurcation=1,
        param_index=param_index,
        linked_param_indices=linked_param_indices,
        a=_as_float(get(run_config, "palcAggressiveness", 0.5), 0.5),
        ode_jacobian_method=_ode_jacobian_method_from_run_config(run_config)
    )
    max_period = _as_int(get(run_config, "atlasMaxPeriod", 4), 4)
    atlas_cfg = AtlasConfig(
        max_period=max_period,
        periods=collect(1:max_period),
        brute_force=bf_config,
        continuation=cont_config,
        recon_steps=max(24, bf_steps ÷ 2),
        recon_precision=sys isa ContinuousODE ? 1e-3 : 1e-4,
        window_min_support=3,
        window_merge_gap=1,
        seed_points_per_window=4,
        seed_box_padding=0.15,
        skeleton_retry_budget=2,
        continuation_retry_budget=2,
        max_refinement_depth=1,
        max_total_windows=64,
        max_total_branches=64,
        coverage_threshold=0.75,
        threaded=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
        cache_enabled=false,
        reseed=ReseedConfig(enabled=false, max_attempts=0, n_skeleton_initial=1)
    )

    rc_basins_bif_param_raw = get(run_config, "rcBasinsBifParam", nothing)
    basins_bif_param = if isnothing(rc_basins_bif_param_raw)
        (param_min + param_max) / 2.0
    else
        value = _as_float(rc_basins_bif_param_raw, (param_min + param_max) / 2.0)
        param_min <= value <= param_max || throw(ArgumentError(
            "Representative basin parameter must lie within [$param_min, $param_max]; got $value."
        ))
        value
    end

    x_index = clamp(_as_int(get(run_config, "basinsXIndex", 1), 1), 1, sys.dim)
    y_index = clamp(_as_int(get(run_config, "basinsYIndex", min(sys.dim, 2)), min(sys.dim, 2)), 1, sys.dim)
    ic_template = if sys isa ContinuousODE
        _as_float_vector(get(run_config, "basinsIcTemplate", sys.default_initial_state), sys.default_initial_state)
    else
        _as_float_vector(get(run_config, "basinsIcTemplate", Float64[]), Float64[])
    end

    basins_fixed_params = copy(base_params)
    for idx in vcat([param_index], linked_param_indices)
        basins_fixed_params[idx] = basins_bif_param
    end

    basins_cfg = BasinsConfig(
        bif_param=basins_bif_param,
        max_period=_as_int(get(run_config, "basinsMaxPeriod", sys isa ContinuousODE ? 6 : 8), sys isa ContinuousODE ? 6 : 8),
        precision=_as_float(get(run_config, "basinsPrecision", sys isa ContinuousODE ? 1e-3 : 1e-4), sys isa ContinuousODE ? 1e-3 : 1e-4),
        iterations=_as_int(get(run_config, "bfIterations", sys isa ContinuousODE ? 120 : 260), sys isa ContinuousODE ? 120 : 260),
        x_min=_as_float(get(run_config, "gridXMin", -2.0), -2.0),
        x_max=_as_float(get(run_config, "gridXMax", 2.0), 2.0),
        x_steps=_as_int(get(run_config, "gridXSteps", 20), 20),
        y_min=_as_float(get(run_config, "gridYMin", -2.0), -2.0),
        y_max=_as_float(get(run_config, "gridYMax", 2.0), 2.0),
        y_steps=_as_int(get(run_config, "gridYSteps", 20), 20),
        fixed_params=basins_fixed_params,
        param_index=param_index,
        min_crossing_time=sys isa ContinuousODE ? _workbench_min_crossing_time(run_config) : 0.0,
        x_index=x_index,
        y_index=y_index,
        ic_template=ic_template
    )

    return RobustChaosConfig(
        lyapunov=lyap_cfg,
        atlas=atlas_cfg,
        basins=basins_cfg,
        min_lyapunov_positive_fraction=_as_float(get(run_config, "rcMinLyapunovPositiveFraction", 0.9), 0.9),
        min_lyapunov_resolved_fraction=_as_float(get(run_config, "rcMinLyapunovResolvedFraction", 0.9), 0.9),
        min_chaotic_basin_fraction=_as_float(get(run_config, "rcMinChaoticBasinFraction", 0.8), 0.8),
        min_basin_resolved_fraction=_as_float(get(run_config, "rcMinBasinResolvedFraction", 0.8), 0.8)
    )
end

function _run_robust_chaos_analysis(sys::DynamicalSystem,
                                    base_params::Vector{Float64},
                                    run_config::Dict{String, Any};
                                    log::Union{Nothing, Function}=nothing,
                                    system_key::Union{Nothing, AbstractString}=nothing,
                                    system_options::Union{Nothing, AbstractDict}=nothing,
                                    import_source::Union{Nothing, AbstractDict}=nothing,
                                    _source_sessions_override::Union{Nothing, Dict{String, Any}}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    initial_point = _workbench_initial_point_override(sys, run_config)

    param_min = _as_float(get(run_config, "paramMin", 0.0), 0.0)
    param_max = _as_float(get(run_config, "paramMax", 1.0), 1.0)
    isfinite(param_min) && isfinite(param_max) && param_max > param_min || throw(ArgumentError(
        "Robust-chaos certificate requires finite parameter bounds with paramMax > paramMin; " *
        "got paramMin=$param_min and paramMax=$param_max."
    ))

    rc_cfg = _build_robust_chaos_config(sys, base_params, run_config, param_index, linked_param_indices, param_min, param_max)
    lyap_cfg = rc_cfg.lyapunov
    cont_config = rc_cfg.atlas.continuation
    atlas_cfg = rc_cfg.atlas
    basins_cfg = rc_cfg.basins
    basins_bif_param = basins_cfg.bif_param

    # --- Source-result reuse ---
    # Attempt to reuse a completed atlas or lyapunov_diagram session result as
    # evidence for the corresponding certificate layer.  All checks are conservative
    # and every failure falls back to fresh computation without aborting the run.
    source_session_id = let v = get(run_config, "rcSourceSessionId", nothing)
        s = _as_string(v, "")
        isempty(s) ? nothing : s
    end

    source_reuse_info = Dict{String, Any}()
    supplied_atlas_result = nothing
    supplied_lyapunov_result = nothing

    if !isnothing(source_session_id)
        # Briefly acquire the lock to get a reference to the source session; analysis
        # runs outside the lock so this is safe for long-running certificates.
        sessions_snap = if isnothing(_source_sessions_override)
            lock(_WORKBENCH_LOCK) do
                haskey(_WORKBENCH_SESSIONS, source_session_id) ?
                    Dict{String, Any}("session" => _WORKBENCH_SESSIONS[source_session_id]) :
                    Dict{String, Any}()
            end
        else
            _source_sessions_override
        end

        source_session = get(sessions_snap, "session", nothing)

        if isnothing(source_session)
            !isnothing(log) && log("Source reuse: session '$source_session_id' not found in active sessions; computing all layers.")
            source_reuse_info["sourceSessionId"] = source_session_id
            source_reuse_info["fallbackReason"] = "source session not found"
        else
            source_reuse_info["sourceSessionId"] = source_session_id
            source_reuse_info["sourceAnalysisType"] = source_session.analysis_type

            # Workbench-level compatibility: same model identity, parameterization,
            # initial condition, and numerical context for the reusable source layer.
            same_system = isnothing(system_key) ?
                source_session.system.name == sys.name :
                source_session.system_key == String(system_key)
            same_system_options = isnothing(system_options) ||
                _plain(source_session.system_options) == _plain(system_options)
            same_import_source = isnothing(import_source) ||
                _workbench_import_fingerprint(source_session.import_source) ==
                _workbench_import_fingerprint(import_source)
            src_rc = _jsonish_dict(source_session.run_config)
            same_interval = (
                isapprox(_as_float(get(src_rc, "paramMin", NaN), NaN), param_min; rtol=1e-12, atol=0.0) &&
                isapprox(_as_float(get(src_rc, "paramMax", NaN), NaN), param_max; rtol=1e-12, atol=0.0)
            )
            same_bif_param = _as_string(get(src_rc, "bifurcationParam", ""), "") ==
                             _as_string(get(run_config, "bifurcationParam", ""), "")
            same_base_params = source_session.base_params == base_params
            source_linked = _robust_chaos_string_list(src_rc, "linkedBifurcationParams")
            current_linked = _robust_chaos_string_list(run_config, "linkedBifurcationParams")
            same_linked = source_linked == current_linked
            same_initial_point = _workbench_initial_point_override(source_session.system, src_rc) == initial_point
            common_numerics_match = if sys isa ContinuousODE
                _as_string(get(src_rc, "solver", "auto"), "auto") ==
                    _as_string(get(run_config, "solver", "auto"), "auto") &&
                isapprox(_as_float(get(src_rc, "reltol", NaN), NaN), _as_float(get(run_config, "reltol", NaN), NaN); rtol=1e-12) &&
                isapprox(_as_float(get(src_rc, "abstol", NaN), NaN), _as_float(get(run_config, "abstol", NaN), NaN); rtol=1e-12) &&
                isapprox(_workbench_min_crossing_time(src_rc), _workbench_min_crossing_time(run_config); rtol=1e-12)
            else
                true
            end

            if !same_system || !same_system_options || !same_import_source ||
               !same_interval || !same_bif_param || !same_base_params ||
               !same_linked || !same_initial_point || !common_numerics_match
                reason = !same_system ? "system key mismatch" :
                         !same_system_options ? "system constructor options mismatch" :
                         !same_import_source ? "import source mismatch" :
                         !same_interval ? "parameter interval mismatch (source=[$(get(src_rc, "paramMin", "?")), $(get(src_rc, "paramMax", "?"))], cert=[$param_min, $param_max])" :
                         !same_bif_param ? "bifurcationParam mismatch" :
                         !same_base_params ? "base parameter mismatch" :
                         !same_linked ? "linked parameter mismatch" :
                         !same_initial_point ? "initial point mismatch" :
                         "solver or tolerance mismatch"
                !isnothing(log) && log("Source reuse: session '$source_session_id' incompatible ($reason); computing all layers.")
                source_reuse_info["fallbackReason"] = reason
            elseif source_session.analysis_type == "atlas"
                candidate = get(source_session.data, "atlas_result", nothing)
                if candidate isa AtlasResult
                    # Check atlas-specific settings: periods searched cover configured range
                    src_periods_raw = Int[_as_int(x) for x in get(_jsonish_dict(candidate.diagnostics), "periods", Int[])]
                    required_periods = Set(rc_cfg.atlas.periods)
                    missing_ps = setdiff(required_periods, Set(src_periods_raw))
                    if !isempty(missing_ps)
                        reason = "atlas source searched periods $(sort(src_periods_raw)); cert needs $( sort(collect(required_periods))); missing $(sort(collect(missing_ps)))"
                        !isnothing(log) && log("Source reuse: atlas incompatible ($reason); computing all layers.")
                        source_reuse_info["fallbackReason"] = reason
                    else
                        supplied_atlas_result = candidate
                        source_reuse_info["reusedLayers"] = ["atlas"]
                        !isnothing(log) && log("Source reuse: will pass source atlas result (session=$source_session_id) to certificate layer 2.")
                    end
                else
                    reason = "atlas session data missing atlas_result"
                    !isnothing(log) && log("Source reuse: $reason; computing all layers.")
                    source_reuse_info["fallbackReason"] = reason
                end
            elseif source_session.analysis_type == "lyapunov_diagram"
                candidate = get(source_session.data, "lyapunov_diagram", nothing)
                if candidate isa LyapunovDiagramResult
                    # Check lyapunov-specific settings that affect the evidence
                    src_steps = _as_int(get(src_rc, "lyapunovSteps", -1), -1)
                    cert_steps = lyap_cfg.param_steps
                    src_transient = _as_int(get(src_rc, "lyapunovTransient", -1), -1)
                    src_iterations = _as_int(get(src_rc, "lyapunovIterations", -1), -1)
                    src_perturbation = _as_float(get(src_rc, "lyapunovPerturbation", NaN), NaN)
                    src_neutral_tol = _as_float(get(src_rc, "lyapunovNeutralTolerance", NaN), NaN)
                    src_divergence = let v = get(src_rc, "lyapunovDivergenceCutoff", nothing)
                        isnothing(v) ? Inf : _as_float(v, Inf)
                    end

                    lya_compat = (
                        src_steps == cert_steps &&
                        src_transient == lyap_cfg.transient &&
                        src_iterations == lyap_cfg.iterations &&
                        isfinite(src_perturbation) &&
                        isapprox(src_perturbation, lyap_cfg.perturbation; rtol=1e-12) &&
                        isfinite(src_neutral_tol) &&
                        isapprox(src_neutral_tol, lyap_cfg.neutral_tolerance; rtol=1e-12) &&
                        (isinf(src_divergence) || isinf(lyap_cfg.divergence_cutoff) ?
                            isinf(src_divergence) && isinf(lyap_cfg.divergence_cutoff) :
                            isapprox(src_divergence, lyap_cfg.divergence_cutoff; rtol=1e-10))
                    )
                    if !lya_compat
                        reason = "lyapunov settings differ (steps: $src_steps vs $cert_steps, transient: $src_transient vs $(lyap_cfg.transient), iterations: $src_iterations vs $(lyap_cfg.iterations))"
                        !isnothing(log) && log("Source reuse: lyapunov source incompatible ($reason); computing all layers.")
                        source_reuse_info["fallbackReason"] = reason
                    else
                        supplied_lyapunov_result = candidate
                        source_reuse_info["reusedLayers"] = ["lyapunov"]
                        !isnothing(log) && log("Source reuse: will pass source Lyapunov result (session=$source_session_id) to certificate layer 1.")
                    end
                else
                    reason = "lyapunov_diagram session data missing lyapunov_diagram result"
                    !isnothing(log) && log("Source reuse: $reason; computing all layers.")
                    source_reuse_info["fallbackReason"] = reason
                end
            else
                reason = "analysis type '$(source_session.analysis_type)' does not support direct layer reuse (only atlas and lyapunov_diagram)"
                !isnothing(log) && log("Source reuse: $reason; computing all layers.")
                source_reuse_info["fallbackReason"] = reason
            end
        end
    end

    !isnothing(log) && log("Robust-chaos certificate started: param_index=$(param_index), interval=[$(param_min), $(param_max)], lyapunov_steps=$(lyap_cfg.param_steps), atlas_max_period=$(atlas_cfg.max_period), basins_grid=$(basins_cfg.x_steps + 1)x$(basins_cfg.y_steps + 1), basins_bif_param=$(basins_bif_param)")
    started_ns = time_ns()

    solver_obj = sys isa ContinuousODE ?
        _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params) :
        nothing
    evidence = if sys isa ContinuousODE
        reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
        abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
        _robust_chaos_evidence(
            sys,
            rc_cfg;
            initial_point=copy(initial_point),
            solver=solver_obj,
            reltol=reltol,
            abstol=abstol,
            log=log,
            lyapunov_result=supplied_lyapunov_result,
            atlas_result=supplied_atlas_result,
        )
    else
        _robust_chaos_evidence(
            sys,
            rc_cfg;
            initial_point=copy(initial_point),
            log=log,
            lyapunov_result=supplied_lyapunov_result,
            atlas_result=supplied_atlas_result,
        )
    end
    cert = evidence.certificate

    !isnothing(log) && log("Robust-chaos certificate complete: overall_verdict=$(cert.overall_verdict) in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")

    atlas_snapshot_id = string(uuid4())
    atlas_entries = _atlas_branch_entries_for_snapshot(
        evidence.atlas,
        atlas_snapshot_id,
        cont_config,
        sys,
        base_params;
        solver=solver_obj,
        reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
        abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
        diagnostic_max_points=_branch_diagnostic_max_points(sys, run_config),
    )
    atlas_snapshot = WorkbenchSnapshot(
        atlas_snapshot_id,
        "Certificate atlas evidence",
        atlas_entries,
        now(),
        Dict{String, Any}[],
    )

    result_data = Dict{String, Any}(
        "robust_chaos_certificate" => cert,
        "robust_chaos_evidence" => evidence,
        "robust_chaos_atlas_snapshot" => atlas_snapshot,
        "robust_chaos_cont_config" => cont_config,
    )
    if !isempty(source_reuse_info)
        result_data["diagnostics"] = Dict{String, Any}("sourceReuse" => source_reuse_info)
    end
    return result_data, nothing
end

function _region_axis_params(sys::DynamicalSystem, run_config::Dict{String, Any})
    length(sys.param_names) >= 2 || error("Robust-chaos region certification requires a system with at least two parameters.")
    a_param = Symbol(_as_string(get(run_config, "mapAParam", String(first(sys.param_names))), String(first(sys.param_names))))
    b_param = Symbol(_as_string(get(run_config, "mapBParam", String(sys.param_names[min(2, end)])), String(sys.param_names[min(2, end)])))
    a_index = something(findfirst(==(a_param), sys.param_names), 1)
    b_index = something(findfirst(==(b_param), sys.param_names), min(length(sys.param_names), 2))
    a_linked = _resolve_map_linked_param_indices(sys, run_config, "mapALinkedParams", a_index, b_index)
    b_linked = _resolve_map_linked_param_indices(sys, run_config, "mapBLinkedParams", b_index, a_index)
    return a_index, b_index, a_linked, b_linked
end

function _region_map_config(
    sys::DynamicalSystem,
    base_params::Vector{Float64},
    run_config::Dict{String, Any};
    lyapunov_enabled::Bool=false,
)
    a_index, b_index, a_linked, b_linked = _region_axis_params(sys, run_config)
    map_bailout_enabled = _as_bool(get(run_config, "mapDivergenceBailout", false), false)
    cutoff_raw = get(run_config, "mapAmplitudeCutoff", nothing)
    cutoff = isnothing(cutoff_raw) ? 500.0 : _as_float(cutoff_raw, 500.0)
    cutoff = isfinite(cutoff) && cutoff > 0 ? cutoff : 500.0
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
        divergence_cutoff=map_bailout_enabled ? cutoff : Inf,
        reuse_neighbor_seeds=false,
        lyapunov_enabled=lyapunov_enabled,
        lyapunov_iterations=_as_int(get(run_config, "mapLyapunovIterations", 0), 0),
        lyapunov_transient=haskey(run_config, "mapLyapunovTransient") ? _optional_nonnegative_int(get(run_config, "mapLyapunovTransient", nothing), "mapLyapunovTransient") : nothing,
        lyapunov_perturbation=_as_float(get(run_config, "mapLyapunovPerturbation", 1e-8), 1e-8),
        lyapunov_neutral_tolerance=_as_float(get(run_config, "mapLyapunovNeutralTolerance", 1e-3), 1e-3),
        lyapunov_method=_workbench_lyapunov_method(run_config),
        min_crossing_time=_workbench_min_crossing_time(run_config)
    )
    return cfg, a_index, b_index, a_linked, b_linked
end

function _region_adaptive_config(run_config::Dict{String, Any}, map_cfg::BifurcationMapConfig)
    na = map_cfg.a_steps + 1
    nb = map_cfg.b_steps + 1
    raw_budget = get(run_config, "mapAdaptiveTotalBudget", nothing)
    default_budget = max(4 * na * nb, 1024)
    total_budget = isnothing(raw_budget) ? default_budget : max(_as_int(raw_budget, default_budget), 1)
    total_budget >= na * nb || error("mapAdaptiveTotalBudget ($(total_budget)) must be at least (A steps+1)×(B steps+1) = $(na * nb).")
    max_depth = something(_optional_nonnegative_int(get(run_config, "mapAdaptiveMaxDepth", 4), "mapAdaptiveMaxDepth"), 4)
    min_confidence = isnothing(get(run_config, "mapAdaptiveMinConfidence", nothing)) ? 0.0 :
        _as_float(get(run_config, "mapAdaptiveMinConfidence", nothing), NaN)
    confidence_delta = isnothing(get(run_config, "mapAdaptiveConfidenceDelta", nothing)) ? 0.0 :
        _as_float(get(run_config, "mapAdaptiveConfidenceDelta", nothing), NaN)
    isfinite(min_confidence) && 0.0 <= min_confidence <= 1.0 ||
        error("mapAdaptiveMinConfidence must be a finite number in [0, 1].")
    isfinite(confidence_delta) && 0.0 <= confidence_delta <= 1.0 ||
        error("mapAdaptiveConfidenceDelta must be a finite number in [0, 1].")
    return AdaptiveMapConfig(
        total_budget=total_budget,
        max_depth=max_depth,
        refine_on_period_disagreement=true,
        refine_on_status_disagreement=true,
        min_confidence=min_confidence,
        confidence_delta=confidence_delta,
    )
end

function _build_robust_chaos_region_config(
    sys::DynamicalSystem,
    base_params::Vector{Float64},
    run_config::Dict{String, Any},
)
    map_cfg, a_index, b_index, a_linked, b_linked = _region_map_config(sys, base_params, run_config)
    field_cfg, _, _, _, _ = _region_map_config(sys, base_params, run_config; lyapunov_enabled=true)
    adaptive_cfg = _region_adaptive_config(run_config, map_cfg)
    axis = Symbol(_as_string(get(run_config, "rcrSliceAxis", "b"), "b"))
    axis in (:a, :b) || error("rcrSliceAxis must be \"a\" or \"b\".")
    primary_index = axis == :a ? a_index : b_index
    primary_links = axis == :a ? a_linked : b_linked
    primary_min = axis == :a ? map_cfg.a_min : map_cfg.b_min
    primary_max = axis == :a ? map_cfg.a_max : map_cfg.b_max
    center_a = (map_cfg.a_min + map_cfg.a_max) / 2
    center_b = (map_cfg.b_min + map_cfg.b_max) / 2
    fixed_params = build_map_params(map_cfg, center_a, center_b)
    bf_steps = _as_int(get(run_config, "bfSteps", max(map_cfg.a_steps, map_cfg.b_steps)), max(map_cfg.a_steps, map_cfg.b_steps))
    bf = BruteForceConfig(
        param_min=primary_min,
        param_max=primary_max,
        param_steps=bf_steps,
        iterations=_as_int(get(run_config, "bfIterations", map_cfg.iterations), map_cfg.iterations),
        transient=_as_int(get(run_config, "bfTransient", max(1, map_cfg.iterations ÷ 2)), max(1, map_cfg.iterations ÷ 2)),
        param_index=primary_index,
        fixed_params=copy(fixed_params),
        linked_param_indices=copy(primary_links),
        min_crossing_time=_workbench_min_crossing_time(run_config)
    )
    cont = ContinuationConfig(
        p_min=primary_min,
        p_max=primary_max,
        ds=_as_float(get(run_config, "ds", 0.01), 0.01),
        dsmax=_as_float(get(run_config, "dsmax", 0.05), 0.05),
        dsmin=_as_float(get(run_config, "dsmin", 1e-6), 1e-6),
        max_steps=_as_int(get(run_config, "maxSteps", 600), 600),
        newton_tol=_as_float(get(run_config, "newtonTol", 1e-8), 1e-8),
        newton_max_iter=_as_int(get(run_config, "newtonMaxIter", 30), 30),
        detect_bifurcation=1,
        param_index=primary_index,
        linked_param_indices=copy(primary_links),
        a=_as_float(get(run_config, "palcAggressiveness", 0.5), 0.5),
        ode_jacobian_method=_ode_jacobian_method_from_run_config(run_config)
    )
    max_period = _as_int(get(run_config, "atlasMaxPeriod", map_cfg.max_period), map_cfg.max_period)
    atlas = AtlasConfig(
        max_period=max_period,
        periods=collect(1:max_period),
        brute_force=bf,
        continuation=cont,
        recon_steps=max(12, bf_steps ÷ 2),
        cache_enabled=false,
        threaded=_as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
        time_budget_s=haskey(run_config, "atlasTimeBudget") && !isnothing(get(run_config, "atlasTimeBudget", nothing)) ?
            _as_float(get(run_config, "atlasTimeBudget", 0.0), 0.0) : nothing,
    )
    basin_primary = (primary_min + primary_max) / 2
    basin_params = copy(fixed_params)
    for idx in vcat([primary_index], primary_links)
        basin_params[idx] = basin_primary
    end
    basins = BasinsConfig(
        bif_param=basin_primary,
        max_period=_as_int(get(run_config, "basinsMaxPeriod", map_cfg.max_period), map_cfg.max_period),
        precision=_as_float(get(run_config, "basinsPrecision", map_cfg.precision), map_cfg.precision),
        iterations=_as_int(get(run_config, "bfIterations", map_cfg.iterations), map_cfg.iterations),
        x_min=_as_float(get(run_config, "gridXMin", -2.0), -2.0),
        x_max=_as_float(get(run_config, "gridXMax", 2.0), 2.0),
        x_steps=_as_int(get(run_config, "gridXSteps", 20), 20),
        y_min=_as_float(get(run_config, "gridYMin", -2.0), -2.0),
        y_max=_as_float(get(run_config, "gridYMax", 2.0), 2.0),
        y_steps=_as_int(get(run_config, "gridYSteps", 20), 20),
        fixed_params=basin_params,
        param_index=primary_index,
        min_crossing_time=sys isa ContinuousODE ? _workbench_min_crossing_time(run_config) : 0.0,
        x_index=clamp(_as_int(get(run_config, "basinsXIndex", 1), 1), 1, sys.dim),
        y_index=clamp(_as_int(get(run_config, "basinsYIndex", min(sys.dim, 2)), min(sys.dim, 2)), 1, sys.dim),
        ic_template=sys isa ContinuousODE ?
            _as_float_vector(get(run_config, "basinsIcTemplate", sys.default_initial_state), sys.default_initial_state) :
            _as_float_vector(get(run_config, "basinsIcTemplate", Float64[]), Float64[])
    )
    return _robust_chaos_region_config(
        map=map_cfg,
        adaptive=adaptive_cfg,
        lyapunov_field=field_cfg,
        atlas=atlas,
        basins=basins,
        slice_axis=axis,
        min_region_area=_as_float(get(run_config, "rcrMinRegionArea", 0.0), 0.0),
        min_lyapunov_positive_fraction=_as_float(get(run_config, "rcMinLyapunovPositiveFraction", 0.9), 0.9),
        min_lyapunov_resolved_fraction=_as_float(get(run_config, "rcMinLyapunovResolvedFraction", 0.9), 0.9),
        min_atlas_slice_fraction=1.0,
        min_chaotic_basin_fraction=_as_float(get(run_config, "rcMinChaoticBasinFraction", 0.8), 0.8),
        min_basin_resolved_fraction=_as_float(get(run_config, "rcMinBasinResolvedFraction", 0.8), 0.8),
        max_atlas_slices_per_region=_as_int(get(run_config, "rcrMaxAtlasSlices", 3), 3),
        max_basin_knots_per_region=_as_int(get(run_config, "rcrMaxBasinKnots", 3), 3),
    )
end

function _robust_chaos_region_initial_point(sys::DynamicalSystem, run_config::AbstractDict{<:AbstractString, <:Any})
    for key in ("initialPoint", "mapInitialPoint")
        point = _workbench_optional_initial_point_override(run_config; key)
        isnothing(point) || return point
    end
    return sys isa ContinuousODE ? copy(sys.default_initial_state) : nothing
end

function _run_robust_chaos_region_analysis(sys::DynamicalSystem,
                                           base_params::Vector{Float64},
                                           run_config::Dict{String, Any};
                                           log::Union{Nothing, Function}=nothing)
    config = _build_robust_chaos_region_config(sys, base_params, run_config)
    initial_point = _robust_chaos_region_initial_point(sys, run_config)
    !isnothing(log) && log("Robust-chaos region certificate started: grid=$(config.map.a_steps + 1)x$(config.map.b_steps + 1), budget=$(config.adaptive.total_budget), max_depth=$(config.adaptive.max_depth), slice_axis=$(config.slice_axis)")
    started_ns = time_ns()
    result = if sys isa ContinuousODE
        solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
        _robust_chaos_region_certificate(
            sys,
            config;
            initial_point=initial_point,
            solver=solver,
            reltol=_as_float(get(run_config, "reltol", 1e-8), 1e-8),
            abstol=_as_float(get(run_config, "abstol", 1e-8), 1e-8),
            min_crossing_time=_workbench_min_crossing_time(run_config),
            log=log,
            compute_backend=_workbench_compute_backend(run_config),
        )
    else
        _robust_chaos_region_certificate(
            sys,
            config;
            initial_point=initial_point,
            log=log,
            compute_backend=_workbench_compute_backend(run_config),
        )
    end
    !isnothing(log) && log("Robust-chaos region certificate complete: regions=$(length(result.regions)), certified=$(count(r -> r.verdict == :certified, result.regions)) in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms")
    return Dict{String, Any}("robust_chaos_region_result" => result), nothing
end

function _run_chaos_design_analysis(sys::DynamicalSystem,
                                    base_params::Vector{Float64},
                                    run_config::Dict{String, Any};
                                    log::Union{Nothing, Function}=nothing)
    param_index = _resolve_param_index(sys, run_config)
    linked_param_indices = _resolve_linked_param_indices(sys, run_config, param_index)
    initial_point = _workbench_initial_point_override(sys, run_config)

    param_min = _as_float(get(run_config, "paramMin", 0.0), 0.0)
    param_max = _as_float(get(run_config, "paramMax", 1.0), 1.0)
    isfinite(param_min) && isfinite(param_max) && param_max > param_min || throw(ArgumentError(
        "Chaos-source design requires finite parameter bounds with paramMax > paramMin; " *
        "got paramMin=$param_min and paramMax=$param_max."
    ))

    design_param_name_raw = _as_string(get(run_config, "cdDesignParam", ""), "")
    isempty(design_param_name_raw) && throw(ArgumentError(
        "Chaos-source design requires a design parameter (cdDesignParam); none was specified."
    ))
    design_param_sym = Symbol(design_param_name_raw)
    design_param_index = something(findfirst(==(design_param_sym), sys.param_names), 0)
    design_param_index >= 1 || throw(ArgumentError(
        "Chaos-source design: cdDesignParam '$design_param_name_raw' is not a declared " *
        "parameter of system '$(sys.name)'. Declared: $(join(String.(sys.param_names), ", "))."
    ))

    all_op_indices = Set(vcat([param_index], linked_param_indices))
    design_param_index ∈ all_op_indices && throw(ArgumentError(
        "Chaos-source design: cdDesignParam '$design_param_name_raw' (index $design_param_index) " *
        "cannot be the same as the operating bifurcation parameter or any of its linked slots."
    ))

    design_min = _as_float(get(run_config, "cdDesignMin", 0.0), 0.0)
    design_max = _as_float(get(run_config, "cdDesignMax", 1.0), 1.0)
    isfinite(design_min) && isfinite(design_max) && design_max > design_min || throw(ArgumentError(
        "Chaos-source design requires finite design bounds with cdDesignMax > cdDesignMin; " *
        "got [$design_min, $design_max]."
    ))

    design_variable = _chaos_design_variable(design_param_sym, design_param_index, design_min, design_max)

    max_amplitude_raw = get(run_config, "cdMaxAmplitude", nothing)
    max_amplitude = isnothing(max_amplitude_raw) ? Inf : _as_float(max_amplitude_raw, Inf)
    target = _chaos_design_target(
        min_amplitude=_as_float(get(run_config, "cdMinAmplitude", 0.0), 0.0),
        max_amplitude=max_amplitude,
        min_spectral_flatness=_as_float(get(run_config, "cdMinSpectralFlatness", 0.0), 0.0),
        min_robustness_score=_as_float(get(run_config, "cdMinRobustnessScore", 0.0), 0.0),
    )

    state_index = _as_int(get(run_config, "cdStateIndex", 1), 1)
    1 <= state_index <= sys.dim || throw(ArgumentError(
        "Signal state index must lie in 1:$(sys.dim); got $state_index."))
    discrete_transient = _as_int(get(run_config, "cdDiscreteTransient", 500), 500)
    discrete_transient >= 0 || throw(ArgumentError(
        "Discrete signal transient must be at least 0; got $discrete_transient."))
    discrete_samples = _as_int(get(run_config, "cdDiscreteSamples", 2048), 2048)
    discrete_samples >= 4 || throw(ArgumentError(
        "Discrete signal samples must be at least 4; got $discrete_samples."))
    discrete_sample_interval = _as_int(get(run_config, "cdDiscreteSampleInterval", 1), 1)
    discrete_sample_interval >= 1 || throw(ArgumentError(
        "Discrete signal sample interval must be at least 1; got $discrete_sample_interval."))
    discrete_window_str = lowercase(_as_string(
        get(run_config, "cdDiscreteWindow", "hann"), "hann"))
    discrete_window_str in ("hann", "none") || throw(ArgumentError(
        "Unknown discrete signal window '$discrete_window_str'; choose hann or none."))
    discrete_window = Symbol(discrete_window_str)
    divergence_cutoff = _as_float(get(run_config, "cdDivergenceCutoff", 1e6), 1e6)
    isfinite(divergence_cutoff) && divergence_cutoff > 0.0 || throw(ArgumentError(
        "Signal divergence cutoff must be finite and greater than 0; got $divergence_cutoff."))

    continuous_signal = if sys isa ContinuousODE
        default_spectrum_stop = isfinite(sys.tspan_hint) && sys.tspan_hint > 0.0 ?
            max(sys.tspan_hint, 20.0) : 20.0
        spectrum_time_start = _as_float(get(run_config, "spectrumTimeStart", 0.0), 0.0)
        spectrum_time_stop = _as_float(
            get(run_config, "spectrumTimeStop", default_spectrum_stop),
            default_spectrum_stop,
        )
        spectrum_dt = _as_float(get(run_config, "spectrumDt", 0.01), 0.01)
        spectrum_tail_fraction = _as_float(
            get(run_config, "spectrumTailFraction", 0.6), 0.6)
        spectrum_window_name = lowercase(_as_string(
            get(run_config, "spectrumWindow", "hann"), "hann"))
        spectrum_window_name in ("hann", "none") || throw(ArgumentError(
            "Unknown signal spectrum window '$spectrum_window_name'; choose hann or none."))
        isfinite(spectrum_time_start) && isfinite(spectrum_time_stop) &&
            spectrum_time_stop > spectrum_time_start || throw(ArgumentError(
                "Signal spectrum requires finite time bounds with stop greater than start."))
        isfinite(spectrum_dt) && 0.0 < spectrum_dt < spectrum_time_stop - spectrum_time_start ||
            throw(ArgumentError("Signal spectrum sample dt must be positive and smaller than the time span."))
        isfinite(spectrum_tail_fraction) && 0.0 < spectrum_tail_fraction <= 1.0 ||
            throw(ArgumentError("Signal spectrum tail fraction must lie in (0, 1]."))
        PowerSpectrumConfig(
            time_start=spectrum_time_start,
            time_stop=spectrum_time_stop,
            dt=spectrum_dt,
            tail_fraction=spectrum_tail_fraction,
            window=Symbol(spectrum_window_name),
            state_index=state_index,
            maxiters=_as_int(get(run_config, "spectrumMaxIters", 10_000_000), 10_000_000),
        )
    else
        nothing
    end

    signal = _chaos_design_signal_config(
        state_index=state_index,
        discrete_transient=discrete_transient,
        discrete_samples=discrete_samples,
        discrete_sample_interval=discrete_sample_interval,
        discrete_window=discrete_window,
        continuous=continuous_signal,
        divergence_cutoff=divergence_cutoff,
    )

    operating_config = _build_robust_chaos_config(
        sys, base_params, run_config, param_index, linked_param_indices, param_min, param_max
    )

    samples_per_axis = _as_int(get(run_config, "cdSamplesPerAxis", 5), 5)
    samples_per_axis >= 2 || throw(ArgumentError(
        "Coarse design samples must be at least 2; got $samples_per_axis."))
    refinement_levels = _as_int(get(run_config, "cdRefinementLevels", 2), 2)
    refinement_levels >= 0 || throw(ArgumentError(
        "Design refinement levels must be at least 0; got $refinement_levels."))
    survivors_per_level = _as_int(get(run_config, "cdSurvivorsPerLevel", 5), 5)
    survivors_per_level >= 1 || throw(ArgumentError(
        "Design survivors per level must be at least 1; got $survivors_per_level."))
    max_evaluations = _as_int(get(run_config, "cdMaxEvaluations", 50), 50)
    max_evaluations >= 1 || throw(ArgumentError(
        "Design max evaluations must be at least 1; got $max_evaluations."))

    cd_cfg = _chaos_design_config(
        operating_config=operating_config,
        variables=[design_variable],
        target=target,
        signal=signal,
        samples_per_axis=samples_per_axis,
        refinement_levels=refinement_levels,
        survivors_per_level=survivors_per_level,
        max_evaluations=max_evaluations,
    )

    !isnothing(log) && log("[PHASE] Chaos design search started: operating=[$(param_min), $(param_max)], design=$(design_param_name_raw) ∈ [$(design_min), $(design_max)], budget=$(cd_cfg.max_evaluations)")
    design_log = message -> begin
        _check_workbench_abort()
        !isnothing(log) && log(message)
        nothing
    end

    solver_params = copy(base_params)
    while length(solver_params) < design_param_index
        push!(solver_params, 0.0)
    end
    solver_params[design_param_index] = design_min
    solver_obj = sys isa ContinuousODE ?
        _workbench_solver(
            sys,
            _as_string(get(run_config, "solver", "auto"), "auto"),
            solver_params,
        ) :
        nothing

    result = if sys isa ContinuousODE
        reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
        abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
        _design_chaos_source(sys, cd_cfg;
            solver=solver_obj,
            reltol=reltol,
            abstol=abstol,
            initial_point=isnothing(initial_point) ? nothing : copy(initial_point),
            log=design_log,
        )
    else
        _design_chaos_source(sys, cd_cfg;
            initial_point=isnothing(initial_point) ? nothing : copy(initial_point),
            log=design_log,
        )
    end

    _check_workbench_abort()
    !isnothing(log) && log("Chaos design search complete: evaluated=$(result.n_evaluated), feasible=$(result.n_feasible), budget_reached=$(result.budget_reached)")

    return Dict{String, Any}("chaos_design_result" => result), nothing
end

function _filippov_event_name(run_config::Dict{String, Any})
    raw = strip(_as_string(get(run_config, "filippovEventName", ""), ""))
    return isempty(raw) ? nothing : raw
end

function _workbench_filippov_grazing_config(run_config::Dict{String, Any})
    t_start = _as_float(get(run_config, "filippovTimeStart", 0.0), 0.0)
    t_stop = _as_float(get(run_config, "filippovTimeStop", 20.0), 20.0)
    t_stop > t_start || error("filippovTimeStop must be greater than filippovTimeStart.")
    sample_count = _as_int(get(run_config, "filippovSampleCount", 800), 800)
    sample_count >= 5 || error("filippovSampleCount must be at least 5.")
    guard_tolerance = _as_float(get(run_config, "filippovGuardTolerance", 1e-8), 1e-8)
    velocity_tolerance = _as_float(get(run_config, "filippovVelocityTolerance", 1e-8), 1e-8)
    acceleration_tolerance = _as_float(get(run_config, "filippovAccelerationTolerance", 1e-8), 1e-8)
    derivative_step = _as_float(get(run_config, "filippovDerivativeStep", 1e-5), 1e-5)
    guard_tolerance >= 0 || error("filippovGuardTolerance must be non-negative.")
    velocity_tolerance >= 0 || error("filippovVelocityTolerance must be non-negative.")
    acceleration_tolerance >= 0 || error("filippovAccelerationTolerance must be non-negative.")
    derivative_step > 0 || error("filippovDerivativeStep must be positive.")
    return _filippov_grazing_config(
        event_name=_filippov_event_name(run_config),
        t_start=t_start,
        t_stop=t_stop,
        sample_count=sample_count,
        guard_tolerance=guard_tolerance,
        velocity_tolerance=velocity_tolerance,
        acceleration_tolerance=acceleration_tolerance,
        derivative_step=derivative_step,
    )
end

function _filippov_param_index(sys::ContinuousODE,
                               run_config::Dict{String, Any},
                               key::AbstractString,
                               fallback_index::Int)
    isempty(sys.param_names) && error("Filippov grazing locus requires a system with parameters.")
    fallback = clamp(fallback_index, 1, length(sys.param_names))
    raw = haskey(run_config, key) ? strip(_as_string(get(run_config, key, ""), "")) : ""
    isempty(raw) && return fallback
    name = Symbol(raw)
    idx = findfirst(==(name), sys.param_names)
    isnothing(idx) && error("Unknown $(key) $(repr(raw)); choose one of $(join(String.(sys.param_names), ", ")).")
    return idx
end

function _filippov_status_counts(statuses)
    counts = Dict{String, Int}()
    for status in statuses
        key = String(status)
        counts[key] = get(counts, key, 0) + 1
    end
    return counts
end

function _run_filippov_grazing_analysis(sys::ContinuousODE,
                                        base_params::Vector{Float64},
                                        run_config::Dict{String, Any};
                                        log::Union{Nothing, Function}=nothing)
    isempty(switching_events(sys)) && error(
        "Filippov grazing requires the continuous system to declare at least one scalar SwitchingEvent guard.")
    cfg = _workbench_filippov_grazing_config(run_config)
    solver = _workbench_solver(sys, _as_string(get(run_config, "solver", "auto"), "auto"), base_params)
    reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8)
    abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8)
    initial_point = _workbench_initial_point_override(sys, run_config)
    mode = _as_string(get(run_config, "filippovMode", "points"), "points")
    mode in ("points", "locus") || error("filippovMode must be \"points\" or \"locus\".")
    !isnothing(log) && log("Filippov grazing started: mode=$(mode), event=$(something(cfg.event_name, "first guard")), tspan=($(cfg.t_start), $(cfg.t_stop)), samples=$(cfg.sample_count)")
    started_ns = time_ns()
    if mode == "locus"
        length(sys.param_names) >= 2 || error("Filippov grazing locus requires at least two system parameters.")
        primary_index = _filippov_param_index(sys, run_config, "filippovPrimaryParam", 1)
        secondary_index = _filippov_param_index(sys, run_config, "filippovSecondaryParam", min(2, length(sys.param_names)))
        primary_index != secondary_index || error("Filippov grazing locus primary and secondary parameters must differ.")
        margin = Symbol(_as_string(get(run_config, "filippovMargin", "minimum"), "minimum"))
        locus_cfg = _filippov_grazing_locus_config(
            grazing=cfg,
            primary_index=primary_index,
            secondary_index=secondary_index,
            primary_min=_as_float(get(run_config, "filippovPrimaryMin", base_params[primary_index]), base_params[primary_index]),
            primary_max=_as_float(get(run_config, "filippovPrimaryMax", base_params[primary_index]), base_params[primary_index]),
            secondary_min=_as_float(get(run_config, "filippovSecondaryMin", base_params[secondary_index]), base_params[secondary_index]),
            secondary_max=_as_float(get(run_config, "filippovSecondaryMax", base_params[secondary_index]), base_params[secondary_index]),
            secondary_steps=_as_int(get(run_config, "filippovSecondarySteps", 20), 20),
            fixed_params=copy(base_params),
            margin=margin,
        )
        result = _filippov_grazing_locus(
            sys,
            locus_cfg;
            initial_point=copy(initial_point),
            solver=solver,
            reltol=reltol,
            abstol=abstol,
        )
        summary = Dict{String, Any}(
            "mode" => "locus",
            "eventName" => result.event_name,
            "sampleCount" => length(result.secondary_values),
            "statusCounts" => _filippov_status_counts(result.statuses),
        )
        !isnothing(log) && log("Filippov grazing locus complete in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms; statuses=$(summary["statusCounts"])")
        return Dict("filippov_locus" => result, "diagnostics" => Dict("filippov" => summary)), nothing
    end

    result = _filippov_grazing_points(
        sys,
        cfg;
        params=copy(base_params),
        initial_point=copy(initial_point),
        solver=solver,
        reltol=reltol,
        abstol=abstol,
    )
    summary = Dict{String, Any}(
        "mode" => "points",
        "eventName" => result.event_name,
        "pointCount" => length(result.points),
        "status" => String(result.status),
        "statusCounts" => _filippov_status_counts(point.status for point in result.points),
    )
    !isnothing(log) && log("Filippov grazing complete in $(((time_ns() - started_ns) / 1.0e6 |> x -> round(x, digits=1))) ms; points=$(length(result.points)), status=$(result.status)")
    return Dict("filippov_grazing" => result, "diagnostics" => Dict("filippov" => summary)), nothing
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

# --- Derived-analysis source resolution -----------------------------------------------------------
# branch_reachability and tolerance_map are derived-only: they consume a completed source session's
# evidence (continuation/atlas branches, or a bifurcation-map periodicity grid) instead of a fresh
# cold run. Unlike robust_chaos source reuse — which silently falls back to fresh computation on any
# mismatch — a derived analysis has no fresh path, so every compatibility failure is raised
# explicitly. `evidence_key` is a stable content hash of the reused evidence (branch ids + serialized
# branches, or the serialized map periodicity grid), independent of the ephemeral source session id,
# so the derived result cache keys on evidence identity rather than session lifetime.
struct _DerivedSource
    kind::String
    source_session_id::String
    source_analysis_type::String
    evidence_key::String
    branches::Vector{BranchResult}
    branch_ids::Vector{String}
    branch_summaries::Vector{Dict{String, Any}}
    map_result::Union{Nothing, BifurcationMapResult}
    provenance::Dict{String, Any}
end

function _derived_source_lookup(source_id::AbstractString;
                                sessions_override::Union{Nothing, AbstractDict}=nothing)
    if isnothing(sessions_override)
        return lock(_WORKBENCH_LOCK) do
            get(_WORKBENCH_SESSIONS, String(source_id), nothing)
        end
    end
    return get(sessions_override, String(source_id), nothing)
end

function _validate_source_session_compatibility(
        source::WorkbenchSession,
        source_id::AbstractString,
        sys::DynamicalSystem,
        system_key::AbstractString,
        resolved_options::AbstractDict,
        import_source::AbstractDict,
        base_params::Vector{Float64};
        check_base_params::Bool=true)
    same_system = isempty(system_key) ?
        (source.system.name == sys.name) :
        (source.system_key == String(system_key))
    same_system || throw(ArgumentError(
        "Source session '$source_id' was produced for a different system; re-stage from a matching run."))
    _plain(source.system_options) == _plain(resolved_options) || throw(ArgumentError(
        "Source session '$source_id' used different system options; re-stage from a matching run."))
    _workbench_import_fingerprint(source.import_source) ==
        _workbench_import_fingerprint(import_source) || throw(ArgumentError(
        "Source session '$source_id' used a different imported-system source; re-stage from a matching run."))
    if check_base_params
        source.base_params == base_params || throw(ArgumentError(
            "Source session '$source_id' used different base parameters; re-stage from a matching run."))
    end
    return source
end

# Content-address the derived source: hash the library serialization of the source evidence, but strip
# the run `timestamp` so an identical source re-computed (or re-opened under a new session id) yields the
# same evidence key. The evidence identity is the source *content* (branch geometry / classified map),
# never when it happened to run.
_strip_volatile_evidence(x) = x
_strip_volatile_evidence(v::AbstractVector) = Any[_strip_volatile_evidence(x) for x in v]
function _strip_volatile_evidence(d::AbstractDict)
    out = Dict{String, Any}()
    for (k, v) in pairs(d)
        String(k) == "timestamp" && continue
        out[String(k)] = _strip_volatile_evidence(v)
    end
    return out
end

_evidence_key(payload) = bytes2hex(sha256(
    Vector{UInt8}(codeunits(_stable_repr(_strip_volatile_evidence(payload))))))

function _resolve_homoclinic_source(
        sys::ContinuousODE,
        system_key::AbstractString,
        resolved_options::AbstractDict,
        import_source::AbstractDict,
        base_params::Vector{Float64},
        run_config::Dict{String, Any};
        sessions_override::Union{Nothing, AbstractDict}=nothing,
        check_base_params::Bool=true)
    connection_kind = Symbol(_as_string(get(run_config, "homoclinicConnectionKind", "homoclinic"), "homoclinic"))
    connection_kind in (:homoclinic, :cycle_connection) || throw(ArgumentError(
        "Unsupported connecting-orbit kind '$(connection_kind)'."))
    source_id = _as_string(get(run_config, "homoclinicSourceSessionId", ""), "")
    isempty(source_id) && throw(ArgumentError(
        "Homoclinic continuation is a derived analysis: stage it from a completed collocation run."))

    source = _derived_source_lookup(source_id; sessions_override=sessions_override)
    isnothing(source) && throw(ArgumentError(
        "Source session '$source_id' is no longer available. Re-open the collocation run and stage the homoclinic continuation again."))
    source.analysis_type == "collocation" || throw(ArgumentError(
        "Homoclinic continuation must derive from a collocation run; source session '$source_id' is a '$(source.analysis_type)' run."))
    _validate_source_session_compatibility(
        source, source_id, sys, system_key, resolved_options, import_source, base_params;
        check_base_params=check_base_params && connection_kind === :homoclinic)

    source_primary_index = _resolve_param_index(sys, source.run_config)
    requested_primary_index = _resolve_param_index(sys, run_config)
    source_primary_index == requested_primary_index || throw(ArgumentError(
        "Source collocation parameter differs from the homoclinic request; re-stage from the source run."))

    orbit_data = _jsonish_dict(get(source.data, "orbit_branch", Dict{String, Any}()))
    seed = _jsonish_dict(get(orbit_data, "connectingOrbitSeed", Dict{String, Any}()))
    isempty(seed) && throw(ArgumentError(
        "Source session '$source_id' does not contain a stored connecting-orbit seed. Re-run collocation with the current workbench version."))

    branch_index = _as_int(get(seed, "branchIndex", 0), 0)
    primary_param_index = _as_int(get(seed, "primaryParamIndex", 0), 0)
    primary_param = _as_float(get(seed, "primaryParam", NaN), NaN)
    orbit_period = _as_int(get(seed, "orbitPeriod", 0), 0)
    return_time = _as_float(get(seed, "returnTime", NaN), NaN)
    t = Float64[_as_float(value, NaN) for value in get(seed, "t", Any[])]
    states = _matrix_from_rows(get(seed, "states", Any[]), Float64)

    branch_index >= 1 || throw(ArgumentError("Stored collocation seed has an invalid branch index."))
    primary_param_index == source_primary_index || throw(ArgumentError(
        "Stored collocation seed parameter metadata does not match its source session."))
    isfinite(primary_param) || throw(ArgumentError(
        "Stored collocation seed parameter is not finite."))
    orbit_period >= 1 || throw(ArgumentError(
        "Stored collocation seed orbit period must be at least one."))
    isfinite(return_time) && return_time > 0 || throw(ArgumentError(
        "Stored collocation seed return time must be finite and positive."))
    length(t) >= 2 && all(isfinite, t) && all(>(0), diff(t)) || throw(ArgumentError(
        "Stored collocation seed time samples must be finite and strictly increasing."))
    size(states) == (sys.dim, length(t)) || throw(ArgumentError(
        "Stored collocation seed state shape $(size(states)) does not match $(sys.dim) states by $(length(t)) samples."))
    all(isfinite, states) || throw(ArgumentError(
        "Stored collocation seed states must be finite."))
    isapprox(last(t) - first(t), return_time; rtol=1e-8, atol=1e-10) ||
        throw(ArgumentError(
            "Stored collocation seed return time does not match its time samples."))

    source_tuple = (
        source_session_id=source_id,
        evidence_key=_evidence_key(seed),
        branch_index=branch_index,
        primary_param_index=primary_param_index,
        primary_param=primary_param,
        orbit_period=orbit_period,
        return_time=return_time,
        t=t,
        states=states,
    )
    connection_kind === :homoclinic && return merge(source_tuple, (connection_kind=:homoclinic,))

    target_id = _as_string(get(run_config, "homoclinicTargetSessionId", ""), "")
    isempty(target_id) && throw(ArgumentError(
        "Cycle-to-cycle connection needs a target collocation session. Mark a source cycle, open a target collocation run, and stage the connection."))
    target_id == source_id && throw(ArgumentError(
        "Cycle-to-cycle connection requires distinct source and target collocation sessions."))
    target_run_config = copy(run_config)
    target_run_config["homoclinicSourceSessionId"] = target_id
    delete!(target_run_config, "homoclinicTargetSessionId")
    delete!(target_run_config, "homoclinicConnectionKind")
    target_tuple = _resolve_homoclinic_source(
        sys, system_key, resolved_options, import_source, base_params,
        target_run_config; sessions_override=sessions_override, check_base_params=false)
    target_tuple.primary_param_index == source_tuple.primary_param_index || throw(ArgumentError(
        "Source and target collocation sessions must use the same continuation parameter."))
    tolerance = _as_float(get(run_config, "cycleSeedPrimaryTolerance", 1e-4), 1e-4)
    abs(target_tuple.primary_param - source_tuple.primary_param) <= tolerance || throw(ArgumentError(
        "Source and target cycle parameter values differ by $(abs(target_tuple.primary_param - source_tuple.primary_param)); " *
        "increase Cycle seed primary tolerance only when the cycles are intentionally nearby seeds for the same connection."))
    return merge(source_tuple, (
        connection_kind=:cycle_connection,
        target=target_tuple,
        target_session_id=target_id,
    ))
end

function _reach_same_param_roles(sys::DynamicalSystem, source_cfg::AbstractDict, derived_cfg::Dict{String, Any})
    src = source_cfg isa Dict{String, Any} ? source_cfg :
        Dict{String, Any}(String(k) => v for (k, v) in pairs(source_cfg))
    p_src = _resolve_param_index(sys, src)
    p_der = _resolve_param_index(sys, derived_cfg)
    p_src == p_der || return false
    return sort(_resolve_linked_param_indices(sys, src, p_src)) ==
           sort(_resolve_linked_param_indices(sys, derived_cfg, p_der))
end

function _resolve_derived_source(analysis_type::AbstractString,
                                 sys::DynamicalSystem,
                                 system_key::AbstractString,
                                 resolved_options::AbstractDict,
                                 import_source::AbstractDict,
                                 base_params::Vector{Float64},
                                 run_config::Dict{String, Any};
                                 log::Union{Nothing, Function}=nothing,
                                 sessions_override::Union{Nothing, AbstractDict}=nothing)
    is_reach = analysis_type == "branch_reachability"
    source_key = is_reach ? "brSourceSessionId" : "tmSourceSessionId"
    source_id = _as_string(get(run_config, source_key, ""), "")
    isempty(source_id) && throw(ArgumentError(is_reach ?
        "Basin reachability is a derived analysis: stage it from a completed continuation or atlas run (no source session was provided)." :
        "Tolerance regime map is a derived analysis: stage it from a completed bifurcation-map run (no source session was provided)."))

    source = _derived_source_lookup(source_id; sessions_override=sessions_override)
    isnothing(source) && throw(ArgumentError(
        "Source session '$source_id' is no longer available. Re-open the source analysis and stage the derived run again."))

    if is_reach
        source.analysis_type in ("continuation", "atlas") || throw(ArgumentError(
            "Basin reachability must derive from a continuation or atlas run; source session '$source_id' is a '$(source.analysis_type)' run."))
    else
        source.analysis_type == "bifurcation_map" || throw(ArgumentError(
            "Tolerance regime map must derive from a bifurcation-map run; source session '$source_id' is a '$(source.analysis_type)' run."))
    end

    _validate_source_session_compatibility(
        source, source_id, sys, system_key, resolved_options, import_source, base_params)

    provenance = Dict{String, Any}(
        "sourceSessionId" => source_id,
        "sourceAnalysisType" => source.analysis_type,
        "sourceSystemKey" => source.system_key,
        "sourceSystemLabel" => source.system_label,
        "statusEvidence" => false,
    )

    if is_reach
        _reach_same_param_roles(sys, source.run_config, run_config) || throw(ArgumentError(
            "Source continuation parameter role differs from the derived request; re-stage from a matching run."))
        snapshot = source.current_snapshot
        (!isnothing(snapshot) && !isempty(snapshot.branches)) || throw(ArgumentError(
            "Source session '$source_id' has no completed branches to measure reachability against."))
        branches = BranchResult[e.branch for e in snapshot.branches]
        branch_ids = String[e.id for e in snapshot.branches]
        summaries = Dict{String, Any}[
            Dict{String, Any}("id" => e.id, "period" => e.branch.period, "source" => e.source)
            for e in snapshot.branches]
        evidence_payload = Dict{String, Any}(
            "kind" => "branch_reachability",
            "branchIds" => branch_ids,
            "branches" => Any[_serialize_branch_result(b) for b in branches],
        )
        evidence_key = _evidence_key(evidence_payload)
        provenance["branchCount"] = length(branch_ids)
        provenance["branchIds"] = branch_ids
        provenance["branchSummaries"] = summaries
        return _DerivedSource("branch_reachability", source_id, source.analysis_type, evidence_key,
                              branches, branch_ids, summaries, nothing, provenance)
    end

    map_result = get(source.data, "bifurcation_map", nothing)
    map_result isa BifurcationMapResult || throw(ArgumentError(
        "Source session '$source_id' does not hold a completed bifurcation-map result."))
    evidence_key = _evidence_key(_serialize_map_result(map_result))
    provenance["mapParamNames"] = [String(map_result.param_names[1]), String(map_result.param_names[2])]
    provenance["mapMaxPeriod"] = map_result.max_period
    return _DerivedSource("tolerance_map", source_id, source.analysis_type, evidence_key,
                          BranchResult[], String[], Dict{String, Any}[], map_result, provenance)
end

function _resolve_workbench_analysis_sources(
        analysis_type::AbstractString,
        sys::DynamicalSystem,
        system_key::AbstractString,
        resolved_options::AbstractDict,
        import_source::AbstractDict,
        base_params::Vector{Float64},
        run_config::Dict{String, Any};
        log::Union{Nothing, Function}=nothing,
        sessions_override::Union{Nothing, AbstractDict}=nothing)
    resolved_run_config = copy(run_config)
    derived_source = nothing
    homoclinic_source = nothing

    if analysis_type in ("branch_reachability", "tolerance_map")
        derived_source = _resolve_derived_source(
            analysis_type, sys, system_key, resolved_options, import_source,
            base_params, resolved_run_config; log=log,
            sessions_override=sessions_override)
        resolved_run_config["sourceEvidenceKey"] = derived_source.evidence_key
        !isnothing(log) && log(
            "Derived source resolved: session='$(derived_source.source_session_id)' " *
            "evidenceKey='$(derived_source.evidence_key)' (content-addressed, session-id independent).")
    elseif analysis_type == "homoclinic"
        sys isa ContinuousODE || error(
            "Homoclinic continuation is currently available only for continuous ODE systems.")
        homoclinic_source = _resolve_homoclinic_source(
            sys, system_key, resolved_options, import_source, base_params,
            resolved_run_config; sessions_override=sessions_override)
        resolved_run_config["sourceEvidenceKey"] = homoclinic_source.evidence_key
        !isnothing(log) && log(
            "Collocation source resolved: session='$(homoclinic_source.source_session_id)' " *
            "evidenceKey='$(homoclinic_source.evidence_key)' (content-addressed, session-id independent).")
    end

    key_config = resolved_run_config
    if !isnothing(derived_source) || !isnothing(homoclinic_source)
        key_config = copy(resolved_run_config)
        delete!(key_config, "brSourceSessionId")
        delete!(key_config, "tmSourceSessionId")
        delete!(key_config, "homoclinicSourceSessionId")
    end
    return (
        run_config=resolved_run_config,
        key_config=key_config,
        derived_source=derived_source,
        homoclinic_source=homoclinic_source,
    )
end

_reach_axis_override_present(value) =
    !isnothing(value) && !(value isa AbstractString && isempty(strip(value)))

function _reach_has_axis_override(run_config::AbstractDict, min_key::AbstractString, max_key::AbstractString)
    return _reach_axis_override_present(get(run_config, min_key, nothing)) &&
           _reach_axis_override_present(get(run_config, max_key, nothing))
end

function _reach_derive_axis_span(branches, index::Int)
    lo = Inf; hi = -Inf
    field = Symbol(:x, index)
    for br in branches
        for pt in _branch_points(br)
            hasproperty(pt, field) || continue
            v = Float64(getproperty(pt, field))
            isfinite(v) || continue
            lo = min(lo, v); hi = max(hi, v)
        end
    end
    (isfinite(lo) && isfinite(hi)) || return nothing
    return (lo, hi)
end

# Seed-grid bounds are derived from the source branch coordinates (padded), never a blind default box,
# so a reachability grid always encloses the branch attractors it is measuring. Explicit brX*/brY*
# overrides win; when only one side is given, the other is still derived from branch coverage.
function _reach_axis_bounds(branches, index::Int, run_config::AbstractDict,
                            min_key::AbstractString, max_key::AbstractString)
    lo_raw = get(run_config, min_key, nothing)
    hi_raw = get(run_config, max_key, nothing)
    have_lo = _reach_axis_override_present(lo_raw)
    have_hi = _reach_axis_override_present(hi_raw)
    if have_lo && have_hi
        lo = _as_float(lo_raw, 0.0); hi = _as_float(hi_raw, 1.0)
        lo < hi || throw(ArgumentError("Seed-grid bound $min_key ($lo) must be < $max_key ($hi)."))
        return (lo, hi)
    end
    derived = _reach_derive_axis_span(branches, index)
    isnothing(derived) && throw(ArgumentError(
        "Cannot derive seed-grid bounds for state axis $index from the source branches (no finite branch coordinates); specify $min_key and $max_key explicitly."))
    lo, hi = derived
    pad = max(0.25 * (hi - lo), 0.5)
    lo_final = have_lo ? _as_float(lo_raw, lo) : lo - pad
    hi_final = have_hi ? _as_float(hi_raw, hi) : hi + pad
    lo_final < hi_final || throw(ArgumentError(
        "Derived seed-grid bounds for state axis $index collapsed to an empty span; specify $min_key and $max_key explicitly."))
    return (lo_final, hi_final)
end

function _branch_reachability_config(sys::DynamicalSystem,
                                     base_params::Vector{Float64},
                                     run_config::Dict{String, Any},
                                     branches,
                                     branch_ids::Vector{String})
    param_index = _resolve_param_index(sys, run_config)
    linked = _resolve_linked_param_indices(sys, run_config, param_index)

    param_min = _as_float(get(run_config, "paramMin", 0.0), 0.0)
    param_max = _as_float(get(run_config, "paramMax", 1.0), 1.0)
    isfinite(param_min) && isfinite(param_max) && param_max > param_min || throw(ArgumentError(
        "Basin reachability requires finite source parameter bounds with paramMax > paramMin; got paramMin=$param_min, paramMax=$param_max."))

    knots = _as_float_vector(get(run_config, "brParamSamples", Float64[]), Float64[])
    filter!(isfinite, knots)
    if isempty(knots)
        n = clamp(_as_int(get(run_config, "brParamKnots", 5), 5), 2, 64)
        knots = collect(range(param_min, param_max; length=n))
    end
    sort!(unique!(knots))

    x_index = clamp(_as_int(get(run_config, "brXIndex", 1), 1), 1, sys.dim)
    y_default = min(sys.dim, 2)
    y_index = clamp(_as_int(get(run_config, "brYIndex", y_default), y_default), 1, sys.dim)
    x_index == y_index && throw(ArgumentError(
        "Basin reachability seed-grid axes must be distinct; got x_index=y_index=$x_index. Set brXIndex/brYIndex to different state coordinates."))

    x_min, x_max = _reach_axis_bounds(branches, x_index, run_config, "brXMin", "brXMax")
    y_min, y_max = _reach_axis_bounds(branches, y_index, run_config, "brYMin", "brYMax")

    max_period = max(1, _as_int(get(run_config, "brMaxPeriod", 8), 8))
    iterations = max(max_period + 1, _as_int(get(run_config, "brIterations", 1000), 1000))
    x_steps = clamp(_as_int(get(run_config, "brXSteps", 50), 50), 2, 400)
    y_steps = clamp(_as_int(get(run_config, "brYSteps", 50), 50), 2, 400)

    config = BranchReachabilityConfig(
        param_samples = knots,
        param_index = param_index,
        linked_param_indices = linked,
        base_params = copy(base_params),
        x_min = x_min, x_max = x_max, x_steps = x_steps,
        y_min = y_min, y_max = y_max, y_steps = y_steps,
        x_index = x_index, y_index = y_index,
        max_period = max_period,
        precision = _as_float(get(run_config, "brPrecision", 1e-4), 1e-4),
        iterations = iterations,
        match_tolerance = _as_float(get(run_config, "brMatchTolerance", 1e-3), 1e-3),
        ambiguity_ratio = _as_float(get(run_config, "brAmbiguityRatio", 0.5), 0.5),
        stability_tol = _as_float(get(run_config, "brStabilityTol", 1e-7), 1e-7),
        branch_ids = copy(branch_ids),
        threaded = _as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
        ode_solver = _as_string(get(run_config, "solver", "auto"), "auto"),
        ode_reltol = _as_float(get(run_config, "reltol", 1e-8), 1e-8),
        ode_abstol = _as_float(get(run_config, "abstol", 1e-8), 1e-8),
        min_crossing_time = sys isa ContinuousODE ? _workbench_min_crossing_time(run_config) : 1e-6,
    )

    seed_grid = Dict{String, Any}(
        "xIndex" => x_index, "yIndex" => y_index,
        "xMin" => x_min, "xMax" => x_max, "xSteps" => x_steps,
        "yMin" => y_min, "yMax" => y_max, "ySteps" => y_steps,
        "xBoundsDerived" => !_reach_has_axis_override(run_config, "brXMin", "brXMax"),
        "yBoundsDerived" => !_reach_has_axis_override(run_config, "brYMin", "brYMax"),
    )
    return config, seed_grid
end

function _run_branch_reachability_analysis(sys::DynamicalSystem,
                                           base_params::Vector{Float64},
                                           run_config::Dict{String, Any},
                                           source::_DerivedSource;
                                           log::Union{Nothing, Function}=nothing)
    config, seed_grid = _branch_reachability_config(sys, base_params, run_config, source.branches, source.branch_ids)

    !isnothing(log) && log("Basin reachability started: $(length(source.branches)) source branch(es), $(length(config.param_samples)) parameter knot(s), seed grid $(config.x_steps)x$(config.y_steps) over state axes ($(config.x_index),$(config.y_index)).")
    started_ns = time_ns()
    result = _branch_reachability(sys, source.branches, config; log=log)
    !isnothing(log) && log("Basin reachability complete in $(round((time_ns() - started_ns) / 1e6, digits=1)) ms; $(length(result.samples)) knot(s).")

    diagnostics = Dict{String, Any}(
        "sourceReuse" => source.provenance,
        "seedGrid" => seed_grid,
    )
    data = Dict{String, Any}(
        "branch_reachability" => result,
        "diagnostics" => diagnostics,
        "source_session_id" => source.source_session_id,
    )
    return data, nothing
end

function _tolerance_from_run_config(run_config::AbstractDict, kind_key::AbstractString, scale_key::AbstractString)
    kind = lowercase(_as_string(get(run_config, kind_key, "uniform"), "uniform"))
    scale = _as_float(get(run_config, scale_key, 0.0), 0.0)
    (isfinite(scale) && scale >= 0) || throw(ArgumentError(
        "Tolerance scale ($scale_key) must be finite and >= 0; got $scale. Use 0 for an exact (no-jitter) component."))
    kind == "gaussian" && return GaussianTolerance(scale)
    kind == "uniform" && return UniformTolerance(scale)
    throw(ArgumentError("Unknown tolerance kind '$kind' for $kind_key; expected 'uniform' or 'gaussian'."))
end

function _tolerance_seed(raw)
    raw === nothing && return ToleranceConfig().seed
    if raw isa Integer
        raw >= 0 || throw(ArgumentError("Tolerance seed must be a non-negative integer; got $raw."))
        return UInt64(raw)
    elseif raw isa AbstractString
        s = strip(raw)
        isempty(s) && return ToleranceConfig().seed
        v = tryparse(UInt64, s)
        isnothing(v) && throw(ArgumentError("Tolerance seed must be a non-negative integer; got '$raw'."))
        return v
    elseif raw isa Real
        (isfinite(raw) && raw >= 0) || throw(ArgumentError("Tolerance seed must be a non-negative integer; got $raw."))
        return UInt64(round(raw))
    end
    throw(ArgumentError("Tolerance seed must be a non-negative integer; got a $(typeof(raw))."))
end

function _run_tolerance_map_analysis(sys::DynamicalSystem,
                                     base_params::Vector{Float64},
                                     run_config::Dict{String, Any},
                                     source::_DerivedSource;
                                     log::Union{Nothing, Function}=nothing)
    map_result = source.map_result
    isnothing(map_result) && throw(ArgumentError("Tolerance regime map has no source bifurcation-map result."))

    tol_a = _tolerance_from_run_config(run_config, "tmToleranceAKind", "tmToleranceAScale")
    tol_b = _tolerance_from_run_config(run_config, "tmToleranceBKind", "tmToleranceBScale")
    n_samples = max(1, _as_int(get(run_config, "tmSamples", 2000), 2000))
    seed = _tolerance_seed(get(run_config, "tmSeed", nothing))

    config = ToleranceConfig(
        tolerance_a = tol_a,
        tolerance_b = tol_b,
        n_samples = n_samples,
        seed = seed,
        threaded = _as_bool(get(run_config, "threaded", Threads.nthreads() > 1), Threads.nthreads() > 1),
        aperiodic_is_regime = _as_bool(get(run_config, "tmAperiodicIsRegime", true), true),
        diverged_is_regime = _as_bool(get(run_config, "tmDivergedIsRegime", true), true),
    )

    !isnothing(log) && log("Tolerance regime map started: $(n_samples) samples/cell, seed=$(seed); periodicity-only classification (status_evidence=false).")
    started_ns = time_ns()
    # No `cells`/`status_codes` supplied: the map runner retains only a periodicity grid, so
    # classification is periodicity-only (status_evidence=false) — declared honestly, never faked.
    result = _tolerance_regime_map(map_result, config)
    !isnothing(log) && log("Tolerance regime map complete in $(round((time_ns() - started_ns) / 1e6, digits=1)) ms.")

    diagnostics = Dict{String, Any}(
        "sourceReuse" => source.provenance,
        "statusEvidence" => false,
    )
    data = Dict{String, Any}(
        "tolerance_map" => result,
        "diagnostics" => diagnostics,
        "source_session_id" => source.source_session_id,
    )
    return data, nothing
end

function _run_workbench_analysis(payload::Dict{String, Any})
    started_ns = time_ns()
    analysis_type = _as_string(get(payload, "analysisType", "atlas"), "atlas")

    system_key = _as_string(get(payload, "systemKey", "vilnius"), "vilnius")
    session_id = string(uuid4())
    log_file = _workbench_log_path(session_id, analysis_type, system_key)
    log = _workbench_logger(log_file)
    _begin_workbench_active_log(log_file) || throw(WorkbenchBusyError("Another run or preview is already running. Wait for it to finish before starting a new run."))
    try
        log("[PHASE] Starting $(analysis_type)")
        log("Starting workbench analysis type='$(analysis_type)' for system='$(system_key)' with Threads.nthreads()=$(Threads.nthreads())")
        system_options = _plain(get(payload, "systemOptions", Dict{String, Any}()))
        run_config = _plain(get(payload, "runConfig", Dict{String, Any}()))
        spec = _workbench_system_spec(system_key)
        _supports_analysis(spec, analysis_type) || error("Analysis '$analysis_type' is not supported for system '$(spec["label"])'.")
        run_config = _sanitize_workbench_run_config(spec, run_config)
        sys, resolved_options = _instantiate_workbench_system(system_key, system_options)

        default_params = get(spec["analysisDefaults"], "analysisParams", Dict{String, Any}())
        merged_run_config = _merge_workbench_run_config(spec["analysisDefaults"], run_config)
        system_kind_str = sys isa ContinuousODE ? "continuous" : "discrete"
        merged_run_config = _workbench_normalize_compute_backend(analysis_type, system_kind_str, merged_run_config)
        merged_run_config = _workbench_normalize_lyapunov_method(analysis_type, system_kind_str, merged_run_config)
        _check_initial_point_lengths(sys, merged_run_config)
        base_params = _resolve_base_params(sys, get(merged_run_config, "analysisParams", Dict{String, Any}()), default_params)
        _apply_workbench_runtime_overrides!(sys, base_params, analysis_type, merged_run_config; log=log)
        log("Resolved run configuration: threaded=$(_as_bool(get(merged_run_config, "threaded", false), false)), paramMin=$(get(merged_run_config, "paramMin", "n/a")), paramMax=$(get(merged_run_config, "paramMax", "n/a"))")

        import_source = _jsonish_dict(get(spec, "importSource", Dict{String, Any}()))

        # Derived analyses resolve their source before cache lookup. The result key
        # uses source content rather than the ephemeral source session id.
        sources = _resolve_workbench_analysis_sources(
            analysis_type, sys, system_key, resolved_options, import_source,
            base_params, merged_run_config; log=log)
        merged_run_config = sources.run_config
        key_config = sources.key_config
        derived_source = sources.derived_source
        homoclinic_source = sources.homoclinic_source
        cache_key = _workbench_result_key(analysis_type, system_key, resolved_options, import_source, base_params, key_config)
        cache_result_file = _workbench_result_path(cache_key, analysis_type, system_key)
        cache_enabled = _as_bool(get(merged_run_config, "fileCache", true), true)

        _prune_cache_write_registry()
        pending_write = nothing
        if cache_enabled
            pending_write = _cache_write_status(cache_result_file)
            if !isnothing(pending_write) && pending_write.status == :pending
                log("Waiting for concurrent cache write to complete for '$(cache_result_file)'...")
                pending_write = _wait_for_cache_write(cache_result_file)
            end
        end
        cache_readable = isfile(cache_result_file) &&
            (isnothing(pending_write) || pending_write.status == :complete)
        if cache_enabled && cache_readable
            try
                cached_session = _load_workbench_result(cache_result_file; log_file=log_file)
                cached_session.cache_hit = true
                cached_session.log_file = log_file
                if !isnothing(homoclinic_source)
                    cached_session.run_config = deepcopy(merged_run_config)
                    cached_session.data["source_session_id"] =
                        homoclinic_source.source_session_id
                end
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
        elseif analysis_type == "lyapunov_spectrum"
            _run_lyapunov_spectrum_analysis(sys, base_params, merged_run_config; log=log)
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
        elseif analysis_type == "filippov_grazing"
            sys isa ContinuousODE || error("Filippov grazing is currently available only for continuous ODE systems.")
            _run_filippov_grazing_analysis(sys, base_params, merged_run_config; log=log)
        elseif analysis_type == "collocation"
            sys isa ContinuousODE || error("Collocation orbit continuation is currently available only for continuous ODE systems.")
            _run_collocation_analysis(sys, base_params, merged_run_config; log=log)
        elseif analysis_type == "homoclinic"
            _run_homoclinic_analysis(
                sys, base_params, merged_run_config, homoclinic_source; log=log)
        elseif analysis_type == "skeleton"
            _run_skeleton_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "basins"
            _run_basins_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "bifurcation_map"
            _run_bifurcation_map_analysis(sys, system_key, resolved_options, import_source, base_params, merged_run_config; log=log)
        elseif analysis_type == "branch_reachability"
            _run_branch_reachability_analysis(sys, base_params, merged_run_config, derived_source; log=log)
        elseif analysis_type == "tolerance_map"
            _run_tolerance_map_analysis(sys, base_params, merged_run_config, derived_source; log=log)
        elseif analysis_type == "robust_chaos"
            _run_robust_chaos_analysis(
                sys,
                base_params,
                merged_run_config;
                log=log,
                system_key=system_key,
                system_options=resolved_options,
                import_source=import_source,
            )
        elseif analysis_type == "robust_chaos_region"
            _run_robust_chaos_region_analysis(sys, base_params, merged_run_config; log=log)
        elseif analysis_type == "chaos_design"
            _run_chaos_design_analysis(sys, base_params, merged_run_config; log=log)
        else
            error("Unsupported analysis type '$analysis_type'.")
        end

        _check_workbench_abort()
        log("[PHASE] Finalising")
        runtime_ms = (time_ns() - started_ns) / 1.0e6
        log("Numerics complete in $(round(runtime_ms, digits=2)) ms")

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
            cache_payload = _workbench_result_payload(session, cache_result_file)
            write_gen = _register_cache_write(cache_result_file, session_id)
            log("Background cache persistence started for '$(cache_result_file)'.")
            let target = cache_result_file, lf = log_file, payload = cache_payload, gen = write_gen
                Threads.@spawn begin
                    local sz = nothing
                    write_started_ns = time_ns()
                    try
                        sz = _write_workbench_result_payload_atomic(payload, target)
                        lf_logger = isnothing(lf) ? nothing : _workbench_logger(lf)
                        elapsed_ms = (time_ns() - write_started_ns) / 1.0e6
                        isnothing(lf_logger) || lf_logger(
                            "Cache persistence complete in $(round(elapsed_ms, digits=2)) ms: stored $(sz) bytes at '$(target)'.")
                        _complete_cache_write(target, gen; file_size=sz)
                    catch err
                        bt = catch_backtrace()
                        msg = sprint(io -> showerror(io, err, bt))
                        lf_logger = isnothing(lf) ? nothing : _workbench_logger(lf)
                        isnothing(lf_logger) || lf_logger("Cache persistence failed for '$(target)': $(msg)")
                        _complete_cache_write(target, gen; error_msg=msg)
                    end
                end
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
preview. The failure is logged in the per-session progress trail and recorded as
a failure summary so the UI can surface which periods went wrong. The caller's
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

"""
    _create_preview_snapshot(session, payload; on_active=nothing)

Run a refinement preview through the shared progress and abort lifecycle.
`on_active` is a test hook invoked after registration.
"""
function _create_preview_snapshot(session::WorkbenchSession, payload::Dict{String, Any};
                                  on_active::Union{Nothing, Function}=nothing)
    log_file = session.log_file
    isnothing(log_file) && error("Session is missing a log file; cannot start a refinement preview.")
    log = _workbench_logger(log_file)
    _begin_workbench_active_log(log_file) ||
        throw(WorkbenchBusyError("Another run or preview is already running. Wait for it to finish before starting a refinement preview."))
    try
        !isnothing(on_active) && on_active()
        log("[PHASE] Starting preview")
        preview = _create_preview_snapshot_impl(session, payload; log=log)
        _check_workbench_abort()
        log("[PHASE] Finalising")
        return preview
    catch err
        err isa WorkbenchAbortedError && log("[PHASE] Aborted")
        rethrow()
    finally
        _clear_workbench_active_log(log_file)
        _reset_workbench_abort()
    end
end

function _create_preview_snapshot_impl(session::WorkbenchSession, payload::Dict{String, Any}; log::Union{Nothing, Function}=nothing)
    session.analysis_type == "atlas" || error("Manual refinement previews are available only for atlas sessions.")
    !isnothing(session.current_snapshot) || error("No continuation snapshot is available to refine.")
    _check_workbench_abort()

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
            # Sequential path: check between branches so a Stop request lands
            # promptly instead of waiting for every matched branch to finish.
            _check_workbench_abort()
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
        _check_workbench_abort()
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

    preview = WorkbenchSnapshot(
        string(uuid4()),
        "Preview $(length(session.history) + 1)",
        next_entries,
        now(),
        refinement_summary
    )
    _ensure_map_special_points!(session, preview.branches, cont_config; log=log)
    _ensure_border_collision_points!(session, preview.branches, cont_config; log=log)
    return preview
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

const _WORKBENCH_UPLOAD_MAX_BYTES = 1_000_000
const _WORKBENCH_UPLOAD_MAX_FILES = 8

function _validated_upload_name(file_name::AbstractString)
    base = basename(file_name)
    (isempty(base) || base != file_name || startswith(base, '.')) &&
        error("Provide plain file names such as 'my_system.jl' or 'model.json' (got '$(file_name)').")
    occursin(r"^[A-Za-z0-9._-]+$", base) ||
        error("File names may only contain letters, digits, dots, dashes, and underscores (got '$(base)').")
    endswith(lowercase(base), ".jl") || _is_workbench_model_manifest_name(base) ||
        error("Upload Julia source files (.jl) or a custom model manifest ('model.json' / '*.model.json'); got '$(base)'.")
    return base
end

# Uploaded import: the client sends file contents instead of a server-side
# path (drag-drop in the import modal). The files land together
# in a fresh directory under the confined uploads dir and then go through the
# same path-based import machinery — so a dropped model.jl + model.json pair
# resolves exactly like a manifest on disk. Catalog directories stay path-based.
function _register_uploaded_system(payload::Dict{String, Any})
    raw_files = get(payload, "files", Any[])
    raw_files isa AbstractVector || error("Provide 'files' as a list of {name, content} entries.")
    isempty(raw_files) && error("Provide at least one file to upload.")
    length(raw_files) <= _WORKBENCH_UPLOAD_MAX_FILES ||
        error("Uploads are limited to $(_WORKBENCH_UPLOAD_MAX_FILES) files; import a catalog directory by path instead.")

    entries = Tuple{String, String}[]
    for raw in raw_files
        raw isa AbstractDict || error("Each uploaded file must be a {name, content} entry.")
        entry = _jsonish_dict(raw)
        name = _validated_upload_name(_as_string(get(entry, "name", ""), ""))
        content = _as_string(get(entry, "content", ""), "")
        isempty(strip(content)) && error("Uploaded file '$(name)' is empty.")
        sizeof(content) <= _WORKBENCH_UPLOAD_MAX_BYTES ||
            error("Uploaded files are limited to $(div(_WORKBENCH_UPLOAD_MAX_BYTES, 1_000_000)) MB each ('$(name)').")
        any(existing -> existing[1] == name, entries) && error("Duplicate uploaded file name '$(name)'.")
        push!(entries, (name, content))
    end

    upload_dir = joinpath(_workbench_upload_dir(), string(uuid4()))
    mkpath(upload_dir)
    for (name, content) in entries
        write(joinpath(upload_dir, name), content)
    end

    manifest_index = findfirst(entry -> _is_workbench_model_manifest_name(entry[1]), entries)
    source_names = [entry[1] for entry in entries if endswith(lowercase(entry[1]), ".jl")]
    target = if !isnothing(manifest_index)
        entries[manifest_index][1]
    elseif length(source_names) == 1
        only(source_names)
    else
        error("Upload one Julia source file (with its constructor name), or include a 'model.json' manifest describing the files.")
    end

    forwarded = Dict{String, Any}(String(k) => v for (k, v) in pairs(payload) if k != "files")
    forwarded["filePath"] = joinpath(upload_dir, target)
    return _register_imported_systems(forwarded)
end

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
