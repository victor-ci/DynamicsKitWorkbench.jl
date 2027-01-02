function _session_payload(session::WorkbenchSession; omit_current_snapshot::Bool=false)
    periods = _as_int_vector(get(session.run_config, "periods", Int[]), Int[])
    skeleton_params = _as_float_vector(get(session.run_config, "skeletonParams", Float64[]), Float64[])
    atlas_summary = session.analysis_type == "atlas" ? _plain(get(session.data, "coverage_summary", Dict{String, Any}())) : nothing
    diagnostics = _plain(get(session.data, "diagnostics", Dict{String, Any}()))
    current_family_metadata = !isnothing(session.current_snapshot) ? _snapshot_cached_branch_metadata(session, session.current_snapshot) : nothing
    preview_family_metadata = !isnothing(session.preview_snapshot) ? _snapshot_cached_branch_metadata(session, session.preview_snapshot) : nothing
    source_session_id = let v = get(session.data, "source_session_id", nothing)
        s = isnothing(v) ? "" : _as_string(v, "")
        isempty(s) ? nothing : s
    end
    plot_payload = _plot_payload(
        session;
        omit_current_snapshot=omit_current_snapshot,
        current_family_metadata=current_family_metadata,
        preview_family_metadata=preview_family_metadata,
    )
    current_snapshot_payload = if isnothing(session.current_snapshot)
        nothing
    else
        plotted_snapshot = plot_payload isa AbstractDict ?
            get(plot_payload, "currentSnapshot", nothing) : nothing
        if plotted_snapshot isa AbstractDict &&
                get(plotted_snapshot, "branches", nothing) isa AbstractVector
            Dict{String, Any}(
                "id" => session.current_snapshot.id,
                "label" => session.current_snapshot.label,
                "createdAt" => string(session.current_snapshot.created_at),
                "branches" => plotted_snapshot["branches"],
                "refinementSummary" => copy(session.current_snapshot.refinement_summary),
            )
        else
            _snapshot_metadata_payload(
                session,
                session.current_snapshot;
                family_metadata=current_family_metadata,
            )
        end
    end
    Dict(
        "id" => session.id,
        "analysisType" => session.analysis_type,
        "systemKey" => session.system_key,
        "systemLabel" => session.system_label,
        "systemOptions" => _plain(session.system_options),
        "paramNames" => [String(name) for name in session.system.param_names],
        "parameterDocs" => get(_workbench_system_spec(session.system_key), "parameterDocs", Dict{String, Any}()),
        "plot" => plot_payload,
        "currentSnapshot" => current_snapshot_payload,
        "previewSnapshot" => isnothing(session.preview_snapshot) ? nothing : _snapshot_metadata_payload(session, session.preview_snapshot; family_metadata=preview_family_metadata),
        "historyLength" => length(session.history),
        "history" => [_snapshot_summary(snapshot) for snapshot in session.history],
        "periods" => periods,
        "skeletonParams" => skeleton_params,
        "supportsRefinement" => session.analysis_type == "atlas",
        "sourceSessionId" => source_session_id,
        "hasPriorDiscovery" => _session_has_prior_discovery(session),
        "savedFile" => session.saved_file,
        "analysisRuntimeMs" => _session_total_runtime_ms(session),
        "logFile" => session.log_file,
        "resultFile" => session.result_file,
        "cacheKey" => session.cache_key,
        "cacheHit" => session.cache_hit,
        "enrichment" => session.analysis_type == "atlas" ?
            _plain(get(session.data, "enrichment", Dict{String, Any}())) : nothing,
        "cacheWriteStatus" => let rf = session.result_file, e = isnothing(rf) ? nothing : _reported_cache_write_status(rf)
            isnothing(e) ? nothing : Dict("status" => String(e.status), "error" => e.error_message, "fileSize" => e.file_size)
        end,
        "runConfig" => copy(session.run_config),
        "diagnostics" => diagnostics,
        "modeAssimilationView" => let alignment = get(session.data, "mode_assimilation", nothing)
            acceptance = get(session.data, "hardware_acceptance", nothing)
            alignment isa ModeSequenceAlignment ?
                _mode_assimilation_view_payload(
                    session,
                    alignment,
                    acceptance isa HardwareAcceptanceResult ? acceptance : nothing,
                ) :
                nothing
        end,
        "uiState" => _plain(session.ui_state),
        "atlasCoverageSummary" => atlas_summary,
        "atlasGapCount" => session.analysis_type == "atlas" ? length(session.data["atlas_result"].gaps) : nothing,
        "atlasWindowCount" => session.analysis_type == "atlas" ? length(session.data["atlas_result"].windows) : nothing
    )
end

function _certificate_evidence_session_payload(
    session::WorkbenchSession,
    view::AbstractString,
)
    session.analysis_type == "robust_chaos" || error(
        "Evidence views are available only for robust-chaos certificate sessions.")
    analysis_type = get(
        Dict("lyapunov" => "lyapunov_diagram", "atlas" => "atlas", "basins" => "basins"),
        String(view),
        nothing,
    )
    isnothing(analysis_type) && error(
        "Unknown certificate evidence view '$view'. Choose lyapunov, atlas, or basins.")

    payload = _session_payload(session)
    payload["id"] = "$(session.id):evidence:$(view)"
    payload["analysisType"] = analysis_type
    payload["plot"] = _robust_chaos_evidence_plot_payload(session, view)
    payload["supportsRefinement"] = false
    payload["evidenceView"] = String(view)
    payload["evidenceSourceSessionId"] = session.id

    snapshot = view == "atlas" ?
        get(session.data, "robust_chaos_atlas_snapshot", nothing) :
        nothing
    payload["currentSnapshot"] = snapshot isa WorkbenchSnapshot ?
        _snapshot_metadata_payload(session, snapshot) :
        nothing
    payload["previewSnapshot"] = nothing
    payload["history"] = Any[]
    payload["historyLength"] = 0

    evidence = get(session.data, "robust_chaos_evidence", nothing)
    if view == "atlas" && evidence isa RobustChaosEvidence
        payload["atlasCoverageSummary"] = _plain(evidence.atlas.coverage_summary)
        payload["atlasGapCount"] = length(evidence.atlas.gaps)
        payload["atlasWindowCount"] = length(evidence.atlas.windows)
    else
        payload["atlasCoverageSummary"] = nothing
        payload["atlasGapCount"] = nothing
        payload["atlasWindowCount"] = nothing
    end
    return payload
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
    _invalidate_workbench_display_cache!(session)
    _prune_session_trace_cache!(session)
    session.analysis_runtime_ms += session.preview_runtime_ms
    session.preview_runtime_ms = 0.0
    return session
end

function _applied_workbench_result_path(session::WorkbenchSession)
    isnothing(session.result_file) && return nothing
    base, _ = splitext(session.result_file)
    # A result next to a saved session would be listed as another session.
    _path_inside_session_dir(base) && (base = joinpath(_workbench_result_dir(), basename(base)))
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
            # Sequential discovery: check between periods so Stop is honored
            # without waiting for every remaining period to be searched.
            _check_workbench_abort()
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
