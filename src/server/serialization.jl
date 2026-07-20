function _serialize_continuation_config(config::ContinuationConfig)
    Dict(
        "p_min" => config.p_min,
        "p_max" => config.p_max,
        "ds" => config.ds,
        "dsmax" => config.dsmax,
        "dsmin" => config.dsmin,
        "max_steps" => config.max_steps,
        "newton_tol" => config.newton_tol,
        "newton_max_iter" => config.newton_max_iter,
        "detect_bifurcation" => config.detect_bifurcation,
        "param_index" => config.param_index,
        "linked_param_indices" => copy(config.linked_param_indices),
        "a" => config.a,
        "detect_fold" => config.detect_fold,
        "save_sol_every_step" => config.save_sol_every_step,
        "ode_jacobian_method" => string(config.ode_jacobian_method)
    )
end

function _deserialize_continuation_config(data::AbstractDict{<:AbstractString, <:Any})
    ContinuationConfig(
        p_min=_as_float(get(data, "p_min", 0.0), 0.0),
        p_max=_as_float(get(data, "p_max", 1.0), 1.0),
        ds=_as_float(get(data, "ds", 0.01), 0.01),
        dsmax=_as_float(get(data, "dsmax", 0.05), 0.05),
        dsmin=_as_float(get(data, "dsmin", 1e-6), 1e-6),
        max_steps=_as_int(get(data, "max_steps", 600), 600),
        newton_tol=_as_float(get(data, "newton_tol", 1e-8), 1e-8),
        newton_max_iter=_as_int(get(data, "newton_max_iter", 30), 30),
        detect_bifurcation=_as_int(get(data, "detect_bifurcation", 1), 1),
        param_index=_as_int(get(data, "param_index", 1), 1),
        linked_param_indices=_as_int_vector(get(data, "linked_param_indices", Int[]), Int[]),
        a=_as_float(get(data, "a", 0.5), 0.5),
        detect_fold=_as_bool(get(data, "detect_fold", true), true),
        save_sol_every_step=_as_int(get(data, "save_sol_every_step", 1), 1),
        ode_jacobian_method=Symbol(_as_string(get(data, "ode_jacobian_method", "finite_difference"), "finite_difference"))
    )
end



function _serialize_branch_entry(entry::WorkbenchBranchEntry)
    Dict(
        "id" => entry.id,
        "branch" => _serialize_branch_result(entry.branch),
        "source" => entry.source,
        "notes" => copy(entry.notes),
        "metadata" => _plain(entry.metadata)
    )
end

function _deserialize_branch_entry(data::AbstractDict{<:AbstractString, <:Any})
    entry = _branch_entry(
        _deserialize_branch_result(data["branch"]);
        source=_as_string(get(data, "source", "initial"), "initial"),
        notes=[String(item) for item in get(data, "notes", String[])],
        metadata=_jsonish_dict(get(data, "metadata", Dict{String, Any}()))
    )
    entry.id = _as_string(get(data, "id", entry.id), entry.id)
    return entry
end

function _serialize_snapshot(snapshot::WorkbenchSnapshot)
    Dict(
        "id" => snapshot.id,
        "label" => snapshot.label,
        "createdAt" => _serialize_timestamp(snapshot.created_at),
        "branches" => [_serialize_branch_entry(entry) for entry in snapshot.branches],
        "refinementSummary" => _plain(snapshot.refinement_summary)
    )
end

function _deserialize_snapshot(data::AbstractDict{<:AbstractString, <:Any})
    WorkbenchSnapshot(
        _as_string(get(data, "id", string(uuid4())), string(uuid4())),
        _as_string(get(data, "label", "Snapshot"), "Snapshot"),
        WorkbenchBranchEntry[_deserialize_branch_entry(entry) for entry in get(data, "branches", Any[])],
        _deserialize_timestamp(get(data, "createdAt", _serialize_timestamp(now()))),
        Dict{String, Any}[_jsonish_dict(item) for item in get(data, "refinementSummary", Any[])]
    )
end


function _serialize_lyapunov_diagram_result(result::LyapunovDiagramResult)
    Dict(
        "params" => copy(result.params),
        "exponents" => copy(result.exponents),
        "classifications" => String[String(item) for item in result.classifications],
        "estimationStatuses" => String[String(item) for item in result.estimation_statuses],
        "sampleCounts" => copy(result.sample_counts),
        "neutralTolerance" => result.neutral_tolerance,
        "systemName" => result.system_name,
        "paramName" => String(result.param_name),
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _deserialize_lyapunov_diagram_result(data::AbstractDict{<:AbstractString, <:Any})
    LyapunovDiagramResult(
        Float64[_as_float(v) for v in get(data, "params", Float64[])],
        Float64[_as_float(v) for v in get(data, "exponents", Float64[])],
        Symbol[Symbol(_as_string(v, "unresolved")) for v in get(data, "classifications", String[])],
        Symbol[Symbol(_as_string(v, "uncomputed")) for v in get(data, "estimationStatuses", String[])],
        Int[_as_int(v, 0) for v in get(data, "sampleCounts", Int[])],
        _as_float(get(data, "neutralTolerance", 1e-3), 1e-3),
        _as_string(get(data, "systemName", ""), ""),
        Symbol(_as_string(get(data, "paramName", "p"), "p")),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _serialize_lyapunov_spectrum_result(result::LyapunovSpectrumResult)
    Dict(
        "exponents" => copy(result.exponents),
        # convergence is (accumulated intervals × k); ship row-major so it round-trips as a plain
        # nested array and reshapes back to the same orientation.
        "convergence" => [collect(Float64, view(result.convergence, i, :)) for i in 1:size(result.convergence, 1)],
        "estimationStatus" => String(result.estimation_status),
        "sampleCount" => result.sample_count,
        "totalTime" => result.total_time,
        "kind" => String(result.kind),
        "params" => copy(result.params),
        "systemName" => result.system_name,
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _deserialize_lyapunov_spectrum_result(data::AbstractDict{<:AbstractString, <:Any})
    rows = [Float64[_as_float(v) for v in row] for row in get(data, "convergence", Any[])]
    ncols = isempty(rows) ? 0 : length(first(rows))
    convergence = Matrix{Float64}(undef, length(rows), ncols)
    for (i, row) in enumerate(rows)
        length(row) == ncols || error("Serialized Lyapunov spectrum convergence rows must share one width.")
        convergence[i, :] = row
    end
    LyapunovSpectrumResult(
        Float64[_as_float(v) for v in get(data, "exponents", Float64[])],
        convergence,
        Symbol(_as_string(get(data, "estimationStatus", "ok"), "ok")),
        _as_int(get(data, "sampleCount", 0), 0),
        _as_float(get(data, "totalTime", 0.0), 0.0),
        Symbol(_as_string(get(data, "kind", "discrete_map"), "discrete_map")),
        Float64[_as_float(v) for v in get(data, "params", Float64[])],
        _as_string(get(data, "systemName", ""), ""),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _serialize_basins_result(result::BasinsResult)
    Dict(
        "xGrid" => copy(result.x_grid),
        "yGrid" => copy(result.y_grid),
        "periodicity" => Array(result.periodicity),
        "bifParam" => result.bif_param,
        "maxPeriod" => result.max_period,
        "systemName" => result.system_name,
        "timestamp" => _serialize_timestamp(result.timestamp),
        "xIndex" => result.x_index,
        "yIndex" => result.y_index,
        "icTemplate" => copy(result.ic_template)
    )
end

function _deserialize_basins_result(data::AbstractDict{<:AbstractString, <:Any})
    BasinsResult(
        Float64[_as_float(v) for v in data["xGrid"]],
        Float64[_as_float(v) for v in data["yGrid"]],
        _deserialize_int_grid(data["periodicity"]),
        _as_float(get(data, "bifParam", 0.0), 0.0),
        _as_int(get(data, "maxPeriod", 0), 0),
        _as_string(get(data, "systemName", ""), ""),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now()))),
        _as_int(get(data, "xIndex", 1), 1),
        _as_int(get(data, "yIndex", 2), 2),
        Float64[_as_float(v) for v in get(data, "icTemplate", Float64[])]
    )
end

function _deserialize_int_grid(raw)
    if raw isa AbstractMatrix
        return map(value -> Int(_as_int(value, 0)), raw)
    elseif raw isa AbstractVector
        isempty(raw) && return zeros(Int, 0, 0)
        first_item = first(raw)
        if first_item isa AbstractVector
            rows = [Int[_as_int(value, 0) for value in row] for row in raw]
            return reduce(vcat, [reshape(row, 1, :) for row in rows])
        end
        return reshape(Int[_as_int(value, 0) for value in raw], :, 1)
    end
    error("Unsupported integer grid payload of type $(typeof(raw)).")
end

function _serialize_lyapunov_field_result(result::LyapunovFieldResult)
    Dict(
        "aGrid" => copy(result.a_grid),
        "bGrid" => copy(result.b_grid),
        "exponents" => Array(result.exponents),
        "classificationStatusCodes" => Array(result.classification_status_codes),
        "estimationStatusCodes" => Array(result.estimation_status_codes),
        "sampleCounts" => Array(result.sample_counts),
        "neutralTolerance" => result.neutral_tolerance,
        "systemName" => result.system_name,
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _deserialize_lyapunov_field_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = get(data, "paramNames", ["a", "b"])
    return LyapunovFieldResult(
        Float64[_as_float(v) for v in get(data, "aGrid", Float64[])],
        Float64[_as_float(v) for v in get(data, "bGrid", Float64[])],
        _matrix_from_rows(get(data, "exponents", Any[]), Float64),
        _deserialize_int_grid(get(data, "classificationStatusCodes", Any[])),
        _deserialize_int_grid(get(data, "estimationStatusCodes", Any[])),
        _deserialize_int_grid(get(data, "sampleCounts", Any[])),
        _as_float(get(data, "neutralTolerance", 1e-3), 1e-3),
        _as_string(get(data, "systemName", ""), ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _serialize_map_result(result::BifurcationMapResult)
    Dict(
        "aGrid" => copy(result.a_grid),
        "bGrid" => copy(result.b_grid),
        "periodicity" => Array(result.periodicity),
        "maxPeriod" => result.max_period,
        "systemName" => result.system_name,
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "timestamp" => _serialize_timestamp(result.timestamp),
        "lyapunov" => isnothing(result.lyapunov) ? nothing : _serialize_lyapunov_field_result(result.lyapunov)
    )
end

function _deserialize_map_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = get(data, "paramNames", ["a", "b"])
    lyapunov_raw = get(data, "lyapunov", nothing)
    BifurcationMapResult(
        Float64[_as_float(v) for v in data["aGrid"]],
        Float64[_as_float(v) for v in data["bGrid"]],
        _deserialize_int_grid(data["periodicity"]),
        _as_int(get(data, "maxPeriod", 0), 0),
        _as_string(get(data, "systemName", ""), ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now()))),
        lyapunov_raw isa AbstractDict ? _deserialize_lyapunov_field_result(lyapunov_raw) : nothing
    )
end

function _serialize_phase_portrait_result(result::PhasePortraitResult)
    Dict(
        "t" => copy(result.t),
        "trajectory" => Array(result.trajectory),
        "poincarePoints" => Array(result.poincare_points),
        "params" => copy(result.params),
        "systemName" => result.system_name,
        "stateNames" => String.(result.state_names),
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _serialize_power_spectrum_result(result::PowerSpectrumResult)
    Dict(
        "t" => copy(result.t),
        "signal" => copy(result.signal),
        "frequency" => copy(result.frequency),
        "power" => copy(result.power),
        "params" => copy(result.params),
        "stateIndex" => result.state_index,
        "systemName" => result.system_name,
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _matrix_from_rows(rows, ::Type{T}=Float64) where T
    rows isa AbstractMatrix && return T.(rows)
    rows_vec = collect(rows)
    isempty(rows_vec) && return Matrix{T}(undef, 0, 0)
    return T.(reduce(hcat, [T[_as_float(v) for v in row] for row in rows_vec])')
end

function _deserialize_phase_portrait_result(data::AbstractDict{<:AbstractString, <:Any})
    trajectory = _matrix_from_rows(get(data, "trajectory", Any[]), Float64)
    poincare_points = _matrix_from_rows(get(data, "poincarePoints", Any[]), Float64)
    state_names = Symbol[Symbol(_as_string(v, "")) for v in get(data, "stateNames", String[])]
    isempty(state_names) && (state_names = _default_state_names(size(trajectory, 2)))
    PhasePortraitResult(
        Float64[_as_float(v) for v in get(data, "t", Float64[])],
        trajectory,
        poincare_points,
        Float64[_as_float(v) for v in get(data, "params", Float64[])],
        _as_string(get(data, "systemName", ""), ""),
        state_names,
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _deserialize_power_spectrum_result(data::AbstractDict{<:AbstractString, <:Any})
    PowerSpectrumResult(
        Float64[_as_float(v) for v in get(data, "t", Float64[])],
        Float64[_as_float(v) for v in get(data, "signal", Float64[])],
        Float64[_as_float(v) for v in get(data, "frequency", Float64[])],
        Float64[_as_float(v) for v in get(data, "power", Float64[])],
        Float64[_as_float(v) for v in get(data, "params", Float64[])],
        _as_int(get(data, "stateIndex", 1), 1),
        _as_string(get(data, "systemName", ""), ""),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end

function _serialize_codim2_curve_result(result::Codim2CurveResult)
    Dict(
        "primaryValues" => copy(result.primary_values),
        "secondaryValues" => copy(result.secondary_values),
        "validMask" => collect(result.valid_mask),
        "rawCandidates" => [copy(row) for row in result.raw_candidates],
        "candidateSources" => String[String(item) for item in result.candidate_sources],
        "sliceStatuses" => String[String(item) for item in result.slice_statuses],
        "sliceMessages" => copy(result.slice_messages),
        "slicePointCounts" => copy(result.slice_point_counts),
        "sliceSpecialPointCounts" => copy(result.slice_special_point_counts),
        "bifurcationKind" => String(result.bifurcation_kind),
        "period" => result.period,
        "systemName" => result.system_name,
        "paramNames" => [String(result.param_names[1]), String(result.param_names[2])],
        "engine" => String(result.engine),
        "trackingAnchor" => result.tracking_anchor,
        "trackingTolerance" => result.tracking_tolerance,
        "timestamp" => _serialize_timestamp(result.timestamp)
    )
end

function _deserialize_codim2_curve_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = get(data, "paramNames", ["a", "b"])
    Codim2CurveResult(
        Float64[_as_float(v) for v in get(data, "primaryValues", Float64[])],
        Float64[_as_float(v) for v in get(data, "secondaryValues", Float64[])],
        BitVector(Bool[_as_bool(v, false) for v in get(data, "validMask", Bool[])]),
        [Float64[_as_float(v) for v in row] for row in get(data, "rawCandidates", Any[])],
        Symbol[Symbol(_as_string(v, "none")) for v in get(data, "candidateSources", String[])],
        Symbol[Symbol(_as_string(v, "not_run")) for v in get(data, "sliceStatuses", String[])],
        String[_as_string(v, "") for v in get(data, "sliceMessages", String[])],
        Int[_as_int(v, 0) for v in get(data, "slicePointCounts", Int[])],
        Int[_as_int(v, 0) for v in get(data, "sliceSpecialPointCounts", Int[])],
        Symbol(_as_string(get(data, "bifurcationKind", "pd"), "pd")),
        _as_int(get(data, "period", 1), 1),
        _as_string(get(data, "systemName", ""), ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        Symbol(_as_string(get(data, "engine", "slice_tracking"), "slice_tracking")),
        _as_float(get(data, "trackingAnchor", 0.0), 0.0),
        _as_float(get(data, "trackingTolerance", 0.0), 0.0),
        _deserialize_timestamp(get(data, "timestamp", _serialize_timestamp(now())))
    )
end


# A codim-2 session holds curves from whichever engine ran: slice tracking emits
# `Codim2CurveResult` (workbench-owned wire format above), the defining-system engine emits
# `Codim2ContinuationResult` (DynamicsKit owns that wire format — self-describing via its "format"
# tag). Dispatch per item on serialize; on restore, the "format" tag selects the deserializer.
_serialize_codim2_item(item::Codim2CurveResult) = _serialize_codim2_curve_result(item)
_serialize_codim2_item(item::Codim2ContinuationResult) = _serialize_codim2_continuation_result(item)

function _deserialize_codim2_item(data::AbstractDict{<:AbstractString, <:Any})
    return haskey(data, "format") ? _deserialize_codim2_continuation_result(data) :
           _deserialize_codim2_curve_result(data)
end

function _serialize_session_data(session::WorkbenchSession)
    if session.analysis_type == "continuation"
        return Dict(
            "map_special_points" => _plain(get(session.data, "map_special_points", Dict{String, Any}())),
            "border_collision_points" => _plain(get(session.data, "border_collision_points", Dict{String, Any}())),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
        )
    elseif session.analysis_type == "atlas"
        return Dict(
            "brute_force" => _serialize_bruteforce_result(session.data["brute_force"]),
            "atlas_result" => _serialize_atlas_result(session.data["atlas_result"]),
            "cont_config" => _serialize_continuation_config(session.data["cont_config"]),
            "search_min" => copy(session.data["search_min"]),
            "search_max" => copy(session.data["search_max"]),
            "periods" => copy(session.data["periods"]),
            "map_special_points" => _plain(get(session.data, "map_special_points", Dict{String, Any}())),
            "border_collision_points" => _plain(get(session.data, "border_collision_points", Dict{String, Any}())),
            "coverage_summary" => _plain(session.data["coverage_summary"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", session.data["atlas_result"].diagnostics))
        )
    elseif session.analysis_type == "brute_force"
        return Dict(
            "brute_force" => _serialize_bruteforce_result(session.data["brute_force"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "lyapunov_diagram"
        return Dict("lyapunov_diagram" => _serialize_lyapunov_diagram_result(session.data["lyapunov_diagram"]))
    elseif session.analysis_type == "lyapunov_spectrum"
        return Dict("lyapunov_spectrum" => _serialize_lyapunov_spectrum_result(session.data["lyapunov_spectrum"]))
    elseif session.analysis_type == "collocation"
        # The orbit-branch summary is already a plain array bundle (no BifurcationKit internals).
        return Dict("orbit_branch" => _plain(session.data["orbit_branch"]))
    elseif session.analysis_type == "lyapunov_field"
        return Dict(
            "lyapunov_field" => _serialize_lyapunov_field_result(session.data["lyapunov_field"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "codim2_curves"
        return Dict(
            "bifurcation_map" => _serialize_map_result(session.data["bifurcation_map"]),
            "codim2_curves" => [_serialize_codim2_item(item) for item in get(session.data, "codim2_curves", Codim2CurveResult[])],
            "codim2_special_points" => [[_serialize_codim2_special_point(pt)
                                          for pt in pts]
                                         for pts in get(session.data, "codim2_special_points",
                                                        Vector{Codim2SpecialPoint}[])],
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "phase_portrait"
        return Dict("phase_portrait" => _serialize_phase_portrait_result(session.data["phase_portrait"]))
    elseif session.analysis_type == "power_spectrum"
        return Dict(
            "power_spectrum" => [_serialize_power_spectrum_result(item) for item in get(session.data, "power_spectrum", PowerSpectrumResult[])],
            "spectrum_param_name" => String(get(session.data, "spectrum_param_name", Symbol("p"))),
            "spectrum_param_values" => copy(get(session.data, "spectrum_param_values", Float64[]))
        )
    elseif session.analysis_type == "skeleton"
        return Dict("skeleton" => _plain(session.data["skeleton"]), "skeleton_param" => session.data["skeleton_param"])
    elseif session.analysis_type == "basins"
        return Dict(
            "basins" => _serialize_basins_result(session.data["basins"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "bifurcation_map"
        return Dict(
            "bifurcation_map" => _serialize_map_result(session.data["bifurcation_map"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "branch_reachability"
        return Dict(
            "branch_reachability" => _serialize_branch_reachability_result(session.data["branch_reachability"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
            "source_session_id" => _as_string(get(session.data, "source_session_id", ""), "")
        )
    elseif session.analysis_type == "tolerance_map"
        return Dict(
            "tolerance_map" => _serialize_tolerance_map_result(session.data["tolerance_map"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
            "source_session_id" => _as_string(get(session.data, "source_session_id", ""), "")
        )
    elseif session.analysis_type == "robust_chaos"
        cert = get(session.data, "robust_chaos_certificate", nothing)
        isnothing(cert) && return Dict{String, Any}()
        evidence = get(session.data, "robust_chaos_evidence", nothing)
        atlas_snapshot = get(session.data, "robust_chaos_atlas_snapshot", nothing)
        cont_config = get(session.data, "robust_chaos_cont_config", nothing)
        payload = Dict{String, Any}(
            "robust_chaos_certificate" => _serialize_robust_chaos_certificate(cert),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
        )
        evidence isa RobustChaosEvidence &&
            (payload["robust_chaos_evidence"] = _serialize_robust_chaos_evidence(evidence))
        atlas_snapshot isa WorkbenchSnapshot &&
            (payload["robust_chaos_atlas_snapshot"] = _serialize_snapshot(atlas_snapshot))
        cont_config isa ContinuationConfig &&
            (payload["robust_chaos_cont_config"] = _serialize_continuation_config(cont_config))
        return payload
    end
    return Dict{String, Any}()
end

function _deserialize_map_special_points(raw_sets)
    if raw_sets isa AbstractDict
        mapped = Dict{String, Any}()
        for (branch_id, branch_set) in pairs(raw_sets)
            entries = Dict{String, Any}[]
            if branch_set isa AbstractVector
                for sp in branch_set
                    sp isa AbstractDict || continue
                    push!(entries, Dict{String, Any}(String(k) => v for (k, v) in pairs(sp)))
                end
            end
            mapped[String(branch_id)] = entries
        end
        return mapped
    end

    # Version-3 continuation results stored branch sets positionally. Preserve that shape so
    # the payload layer can align it with the single restored continuation snapshot.
    mapped = Vector{Dict{String, Any}}[]
    if raw_sets isa AbstractVector
        for branch_set in raw_sets
            entries = Dict{String, Any}[]
            if branch_set isa AbstractVector
                for sp in branch_set
                    sp isa AbstractDict || continue
                    push!(entries, Dict{String, Any}(String(k) => v for (k, v) in pairs(sp)))
                end
            end
            push!(mapped, entries)
        end
    end
    return mapped
end

# Border-collision point sets restore by branch identity (a `Dict` keyed by `WorkbenchBranchEntry.id`),
# mirroring `_deserialize_map_special_points`. Each stored point is round-tripped through the library
# serializers so restored data is validated/renormalised to the library-owned wire format; a point
# that fails validation (e.g. persisted before a library field change) keeps its raw wire dict so the
# payload layer's defensive reads still surface it.
function _normalize_border_collision_set(branch_set)
    entries = Dict{String, Any}[]
    branch_set isa AbstractVector || return entries
    for sp in branch_set
        sp isa AbstractDict || continue
        wire = Dict{String, Any}(String(k) => v for (k, v) in pairs(sp))
        try
            push!(entries, _serialize_border_collision_point(_deserialize_border_collision_point(wire)))
        catch
            push!(entries, wire)
        end
    end
    return entries
end

function _deserialize_border_collision_points(raw_sets)
    raw_sets === nothing && return Dict{String, Any}()
    if raw_sets isa AbstractDict
        mapped = Dict{String, Any}()
        for (branch_id, branch_set) in pairs(raw_sets)
            mapped[String(branch_id)] = _normalize_border_collision_set(branch_set)
        end
        return mapped
    end

    # Positional fallback, matching the legacy map-special-point shape.
    mapped = Vector{Dict{String, Any}}[]
    if raw_sets isa AbstractVector
        for branch_set in raw_sets
            push!(mapped, _normalize_border_collision_set(branch_set))
        end
    end
    return mapped
end

function _deserialize_session_data(analysis_type::String, data::AbstractDict{<:AbstractString, <:Any})
    if analysis_type == "continuation"
        return Dict{String, Any}(
            "map_special_points" => _deserialize_map_special_points(get(data, "map_special_points", nothing)),
            "border_collision_points" => _deserialize_border_collision_points(get(data, "border_collision_points", nothing)),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}())),
        )
    elseif analysis_type == "atlas"
        brute_force = _deserialize_bruteforce_result(data["brute_force"])
        atlas_result = _deserialize_atlas_result(_jsonish_dict(get(data, "atlas_result", Dict{String, Any}())); brute_force=brute_force)
        return Dict(
            "brute_force" => brute_force,
            "atlas_result" => atlas_result,
            "cont_config" => _deserialize_continuation_config(_jsonish_dict(get(data, "cont_config", Dict{String, Any}()))),
            "search_min" => _as_float_vector(get(data, "search_min", Float64[]), Float64[]),
            "search_max" => _as_float_vector(get(data, "search_max", Float64[]), Float64[]),
            "periods" => _as_int_vector(get(data, "periods", Int[]), Int[]),
            "map_special_points" => _deserialize_map_special_points(get(data, "map_special_points", nothing)),
            "border_collision_points" => _deserialize_border_collision_points(get(data, "border_collision_points", nothing)),
            "coverage_summary" => _jsonish_dict(get(data, "coverage_summary", Dict{String, Any}())),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", atlas_result.diagnostics))
        )
    elseif analysis_type == "brute_force"
        return Dict(
            "brute_force" => _deserialize_bruteforce_result(data["brute_force"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "lyapunov_diagram"
        return Dict("lyapunov_diagram" => _deserialize_lyapunov_diagram_result(data["lyapunov_diagram"]))
    elseif analysis_type == "lyapunov_spectrum"
        return Dict("lyapunov_spectrum" => _deserialize_lyapunov_spectrum_result(data["lyapunov_spectrum"]))
    elseif analysis_type == "collocation"
        return Dict("orbit_branch" => _jsonish_dict(get(data, "orbit_branch", Dict{String, Any}())))
    elseif analysis_type == "lyapunov_field"
        return Dict(
            "lyapunov_field" => _deserialize_lyapunov_field_result(data["lyapunov_field"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "codim2_curves"
        raw_sps = get(data, "codim2_special_points", Any[])
        special_points_per_curve = [Vector{Codim2SpecialPoint}([_deserialize_codim2_special_point(pt) for pt in curve_pts])
                                     for curve_pts in raw_sps]
        return Dict(
            "bifurcation_map" => _deserialize_map_result(data["bifurcation_map"]),
            "codim2_curves" => [_deserialize_codim2_item(item) for item in get(data, "codim2_curves", Any[])],
            "codim2_special_points" => special_points_per_curve,
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "phase_portrait"
        return Dict("phase_portrait" => _deserialize_phase_portrait_result(data["phase_portrait"]))
    elseif analysis_type == "power_spectrum"
        return Dict(
            "power_spectrum" => PowerSpectrumResult[_deserialize_power_spectrum_result(item) for item in get(data, "power_spectrum", Any[])],
            "spectrum_param_name" => Symbol(_as_string(get(data, "spectrum_param_name", "p"), "p")),
            "spectrum_param_values" => Float64[_as_float(v) for v in get(data, "spectrum_param_values", Float64[])]
        )
    elseif analysis_type == "skeleton"
        return Dict("skeleton" => [_jsonish_dict(item) for item in get(data, "skeleton", Any[])], "skeleton_param" => _as_float(get(data, "skeleton_param", 0.0), 0.0))
    elseif analysis_type == "basins"
        return Dict(
            "basins" => _deserialize_basins_result(data["basins"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "bifurcation_map"
        return Dict(
            "bifurcation_map" => _deserialize_map_result(data["bifurcation_map"]),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}()))
        )
    elseif analysis_type == "branch_reachability"
        return Dict(
            "branch_reachability" => _deserialize_branch_reachability_result(_jsonish_dict(data["branch_reachability"])),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}())),
            "source_session_id" => _as_string(get(data, "source_session_id", ""), "")
        )
    elseif analysis_type == "tolerance_map"
        return Dict(
            "tolerance_map" => _deserialize_tolerance_map_result(_jsonish_dict(data["tolerance_map"])),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}())),
            "source_session_id" => _as_string(get(data, "source_session_id", ""), "")
        )
    elseif analysis_type == "robust_chaos"
        raw_cert = get(data, "robust_chaos_certificate", nothing)
        isnothing(raw_cert) && return Dict{String, Any}()
        cert_dict = raw_cert isa AbstractDict ? _jsonish_dict(raw_cert) : Dict{String, Any}()
        isempty(cert_dict) && return Dict{String, Any}()
        cert = _deserialize_robust_chaos_certificate(cert_dict)
        result = Dict{String, Any}(
            "robust_chaos_certificate" => cert,
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}())),
        )
        raw_evidence = get(data, "robust_chaos_evidence", nothing)
        if raw_evidence isa AbstractDict
            evidence = _deserialize_robust_chaos_evidence(_jsonish_dict(raw_evidence))
            result["robust_chaos_evidence"] = evidence
            result["robust_chaos_certificate"] = evidence.certificate
        end
        raw_snapshot = get(data, "robust_chaos_atlas_snapshot", nothing)
        raw_snapshot isa AbstractDict &&
            (result["robust_chaos_atlas_snapshot"] = _deserialize_snapshot(_jsonish_dict(raw_snapshot)))
        raw_cont_config = get(data, "robust_chaos_cont_config", nothing)
        raw_cont_config isa AbstractDict &&
            (result["robust_chaos_cont_config"] =
                _deserialize_continuation_config(_jsonish_dict(raw_cont_config)))
        return result
    end
    return Dict{String, Any}()
end

function _serialize_workbench_session(session::WorkbenchSession)
    Dict(
        "id" => session.id,
        "analysis_type" => session.analysis_type,
        "system_key" => session.system_key,
        "system_label" => session.system_label,
        "system_options" => _plain(session.system_options),
        "import_source" => _plain(session.import_source),
        "base_params" => copy(session.base_params),
        "run_config" => _plain(session.run_config),
        "data" => _serialize_session_data(session),
        "history" => [_serialize_snapshot(snapshot) for snapshot in session.history],
        "current_snapshot" => isnothing(session.current_snapshot) ? nothing : _serialize_snapshot(session.current_snapshot),
        "preview_snapshot" => isnothing(session.preview_snapshot) ? nothing : _serialize_snapshot(session.preview_snapshot),
        "saved_file" => session.saved_file,
        "analysis_runtime_ms" => session.analysis_runtime_ms,
        "preview_runtime_ms" => session.preview_runtime_ms,
        "log_file" => session.log_file,
        "result_file" => session.result_file,
        "cache_key" => session.cache_key,
        "cache_hit" => session.cache_hit,
        "ui_state" => _plain(session.ui_state)
    )
end

function _history_sidecar_path(base_path::String, snapshot_id::String)
    base, ext = splitext(base_path)
    return "$(base).history.$(snapshot_id).jld2"
end

function _write_history_sidecar(snapshot::WorkbenchSnapshot, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    jldsave(file_path; snapshot=_serialize_snapshot(snapshot))
    return file_path
end

function _hydrate_history_snapshot!(snapshot::WorkbenchSnapshot)
    lazy_meta = _lazy_history_metadata(snapshot)
    isnothing(lazy_meta) && return snapshot
    sidecar = _as_string(get(lazy_meta, "sidecarFile", ""), "")
    isempty(sidecar) && error("History snapshot '$(snapshot.label)' has no sidecar file recorded; cannot hydrate.")
    isfile(sidecar) || error("History sidecar file '$sidecar' is missing.")
    raw = JLD2.load(sidecar, "snapshot")
    hydrated = _deserialize_snapshot(raw)
    snapshot.branches = hydrated.branches
    snapshot.refinement_summary = hydrated.refinement_summary
    return snapshot
end

function _lazy_history_snapshot(manifest_entry::AbstractDict{<:AbstractString, <:Any})
    branch_count = _as_int(get(manifest_entry, "branchCount", 0), 0)
    sidecar = _as_string(get(manifest_entry, "sidecarFile", ""), "")
    label = _as_string(get(manifest_entry, "label", "Snapshot"), "Snapshot")
    raw_id = get(manifest_entry, "id", nothing)
    snap_id = (raw_id isa AbstractString && !isempty(raw_id)) ? String(raw_id) : string(uuid4())
    created_at = _deserialize_timestamp(get(manifest_entry, "createdAt", _serialize_timestamp(now())))
    lazy_marker = Dict{String, Any}("__lazy__" => Dict{String, Any}(
        "branchCount" => branch_count,
        "sidecarFile" => sidecar
    ))
    WorkbenchSnapshot(snap_id, label, WorkbenchBranchEntry[], created_at, Dict{String, Any}[lazy_marker])
end

function _serialize_workbench_session_with_sidecars!(session::WorkbenchSession, file_path::String)
    history_manifest = Dict{String, Any}[]
    for snap in session.history
        sidecar = _history_sidecar_path(file_path, snap.id)
        lazy_meta = _lazy_history_metadata(snap)
        if isnothing(lazy_meta)
            _write_history_sidecar(snap, sidecar)
            branch_count = length(snap.branches)
        else
            previous_sidecar = _as_string(get(lazy_meta, "sidecarFile", ""), "")
            if previous_sidecar != sidecar && !isempty(previous_sidecar) && isfile(previous_sidecar)
                cp(previous_sidecar, sidecar; force=true)
            elseif !isfile(sidecar)
                _hydrate_history_snapshot!(snap)
                _write_history_sidecar(snap, sidecar)
            end
            branch_count = _as_int(get(lazy_meta, "branchCount", 0), 0)
            lazy_meta["sidecarFile"] = sidecar
        end
        push!(history_manifest, Dict{String, Any}(
            "id" => snap.id,
            "label" => snap.label,
            "createdAt" => _serialize_timestamp(snap.created_at),
            "branchCount" => branch_count,
            "sidecarFile" => sidecar
        ))
    end
    main = _serialize_workbench_session(session)
    main["history"] = Any[]
    main["history_manifest"] = history_manifest
    main["schema_version"] = 2
    return main
end

function _deserialize_workbench_session(data::AbstractDict{<:AbstractString, <:Any})
    import_source = _jsonish_dict(get(data, "import_source", Dict{String, Any}()))
    !isempty(import_source) && _ensure_imported_spec(import_source)
    system_key = _as_string(get(data, "system_key", ""), "")
    system_options = _jsonish_dict(get(data, "system_options", Dict{String, Any}()))
    sys, resolved_options = _instantiate_workbench_system(system_key, system_options)
    schema_version = _as_int(get(data, "schema_version", 1), 1)
    history = if schema_version >= 2 && haskey(data, "history_manifest")
        WorkbenchSnapshot[_lazy_history_snapshot(_jsonish_dict(entry)) for entry in get(data, "history_manifest", Any[])]
    else
        WorkbenchSnapshot[_deserialize_snapshot(snapshot) for snapshot in get(data, "history", Any[])]
    end
    WorkbenchSession(
        _as_string(get(data, "id", string(uuid4())), string(uuid4())),
        _as_string(get(data, "analysis_type", "atlas"), "atlas"),
        system_key,
        _as_string(get(data, "system_label", sys.name), sys.name),
        sys,
        resolved_options,
        import_source,
        _as_float_vector(get(data, "base_params", Float64[]), Float64[]),
        _jsonish_dict(get(data, "run_config", Dict{String, Any}())),
        _deserialize_session_data(_as_string(get(data, "analysis_type", "atlas"), "atlas"), get(data, "data", Dict{String, Any}())),
        history,
        isnothing(get(data, "current_snapshot", nothing)) ? nothing : _deserialize_snapshot(data["current_snapshot"]),
        isnothing(get(data, "preview_snapshot", nothing)) ? nothing : _deserialize_snapshot(data["preview_snapshot"]),
        get(data, "saved_file", nothing),
        _as_float(get(data, "analysis_runtime_ms", 0.0), 0.0),
        _as_float(get(data, "preview_runtime_ms", 0.0), 0.0),
        get(data, "log_file", nothing),
        get(data, "result_file", nothing),
        get(data, "cache_key", nothing),
        _as_bool(get(data, "cache_hit", false), false),
        _jsonish_dict(get(data, "ui_state", Dict{String, Any}()))
    )
end

function _write_workbench_result(session::WorkbenchSession, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    payload = _serialize_workbench_session(session)
    payload["saved_file"] = nothing
    payload["log_file"] = nothing
    payload["result_file"] = file_path
    payload["cache_hit"] = false
    jldsave(file_path; session=payload)
    return file_path
end

function _load_workbench_result(file_path::String; log_file::Union{Nothing, String}=nothing)
    raw = JLD2.load(file_path, "session")
    session = _deserialize_workbench_session(raw)
    session.id = string(uuid4())
    session.saved_file = nothing
    session.preview_snapshot = nothing
    session.preview_runtime_ms = 0.0
    session.log_file = isnothing(log_file) ? get(raw, "log_file", nothing) : log_file
    session.result_file = file_path
    session.cache_hit = true
    _ensure_session_log_file!(session, "Loaded result cache from $(file_path).")
    return session
end

function _save_workbench_session(session::WorkbenchSession, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    payload = _serialize_workbench_session_with_sidecars!(session, file_path)
    jldsave(file_path; session=payload)
    session.saved_file = file_path
    return file_path
end

# Named sessions live in the workbench session directory so the UI can list
# them without asking for file paths. Names are constrained to a filesystem-
# safe subset; arbitrary-path saves/loads remain supported for parity.
const _WORKBENCH_SESSION_NAME_RE = r"^[A-Za-z0-9][A-Za-z0-9 ._-]{0,79}$"

function _workbench_session_path_for_name(name::AbstractString)
    trimmed = strip(name)
    occursin(_WORKBENCH_SESSION_NAME_RE, trimmed) ||
        error("Session names may use letters, digits, spaces, dots, underscores, and dashes (max 80 characters).")
    return joinpath(_workbench_session_dir(), string(trimmed, ".jld2"))
end

_workbench_session_sidecar_path(file_path::AbstractString) = string(file_path, ".meta.json")

_path_inside_session_dir(file_path::AbstractString) =
    startswith(normpath(abspath(file_path)), string(normpath(abspath(_workbench_session_dir())), '/'))

"""Write the cheap-listing metadata next to a saved session so `GET
/api/sessions` never has to open JLD2 files. Only written for files inside the
session directory — arbitrary-path saves stay a single file."""
function _write_workbench_session_sidecar(session::WorkbenchSession, file_path::AbstractString)
    _path_inside_session_dir(file_path) || return nothing
    sidecar = Dict{String, Any}(
        "systemKey" => session.system_key,
        "systemLabel" => session.system_label,
        "analysisType" => session.analysis_type,
        "historyLength" => length(session.history),
        "savedAt" => string(Dates.now()),
    )
    open(_workbench_session_sidecar_path(file_path), "w") do io
        JSON3.write(io, sidecar)
    end
    return nothing
end

function _list_workbench_sessions()
    dir = _workbench_session_dir()
    isdir(dir) || return Any[]
    items = Any[]
    for file in readdir(dir)
        endswith(file, ".jld2") || continue
        path = joinpath(dir, file)
        info = stat(path)
        entry = Dict{String, Any}(
            "name" => String(first(splitext(file))),
            "filePath" => path,
            "sizeBytes" => info.size,
            "modifiedAt" => string(Dates.unix2datetime(info.mtime)),
        )
        sidecar_path = _workbench_session_sidecar_path(path)
        if isfile(sidecar_path)
            try
                meta = _plain(JSON3.read(read(sidecar_path, String)))
                meta isa AbstractDict && merge!(entry, Dict{String, Any}(String(k) => v for (k, v) in pairs(meta)))
            catch
                # A corrupt sidecar degrades to file info only.
            end
        end
        push!(items, entry)
    end
    sort!(items; by=item -> String(get(item, "modifiedAt", "")), rev=true)
    return items
end

function _delete_workbench_session(file_path::AbstractString)
    isempty(file_path) && error("Provide the file path of the session to delete.")
    _path_inside_session_dir(file_path) ||
        error("Only sessions inside the workbench session directory can be deleted.")
    isfile(file_path) || error("No session file at '$(file_path)'.")
    rm(file_path)
    sidecar = _workbench_session_sidecar_path(file_path)
    isfile(sidecar) && rm(sidecar)
    return nothing
end

function _load_workbench_session(file_path::String)
    raw = JLD2.load(file_path, "session")
    session = _deserialize_workbench_session(raw)
    session.id = string(uuid4())
    session.saved_file = file_path
    isnothing(session.result_file) && (session.result_file = file_path)
    _ensure_session_log_file!(session, "Loaded session from $(file_path).")
    return session
end

"""
Make sure the session has a writable `log_file` after load. The per-session log
is the authoritative progress / failure trail per the development guide, and without one
refinements, applies, discards, and route-level errors all happen silently.
Three cases:

  - `session.log_file` is already a valid path → reuse it (the next append will
    re-create the file if it had been deleted). This is the desired behaviour
    for user-saved sessions: refinement activity is appended to the original log.
  - `session.log_file` is `nothing` (result-cache files blank it on write) or
    empty → assign a freshly-stamped path so this session has somewhere to
    write. The path uses the session's new id, so reloads don't collide.
  - The original path is on a filesystem we can't write to (e.g. a session
    moved between machines) → leave the path as-is; `open(path, "a")` will
    error on first use, surfacing the problem instead of silently swallowing.

`provenance` is appended as the first log line of the (possibly new) file so
the trail self-describes where the session came from.
"""
function _ensure_session_log_file!(session::WorkbenchSession, provenance::AbstractString)
    if isnothing(session.log_file) || isempty(session.log_file)
        session.log_file = _workbench_log_path(session.id, session.analysis_type, session.system_key)
    end
    _append_workbench_log(session.log_file, provenance)
    return session
end

function _restore_snapshot!(session::WorkbenchSession, snapshot_id::String)
    idx = findfirst(snapshot -> snapshot.id == snapshot_id, session.history)
    isnothing(idx) && error("Unknown snapshot '$snapshot_id'.")
    target = session.history[idx]
    _hydrate_history_snapshot!(target)
    !isnothing(session.current_snapshot) && push!(session.history, session.current_snapshot)
    session.current_snapshot = target
    deleteat!(session.history, idx)
    session.preview_snapshot = nothing
    session.preview_runtime_ms = 0.0
    _prune_session_trace_cache!(session)
    return session
end
