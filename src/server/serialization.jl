const _WORKBENCH_SERIALIZED_COMPUTE_BACKENDS = ("cpu", "cuda", "amdgpu", "metal")

"""
Deserialize a stored result's `computeBackend` provenance label. Missing labels are legacy CPU
results; unknown labels are rejected before conversion to avoid interning arbitrary symbols.
"""
function _workbench_deserialize_compute_backend(data::AbstractDict{<:AbstractString, <:Any})
    key = lowercase(strip(_as_string(get(data, "computeBackend", "cpu"), "cpu")))
    key in _WORKBENCH_SERIALIZED_COMPUTE_BACKENDS || throw(ArgumentError(
        "Unknown computeBackend provenance $(repr(key)); expected one of " *
        "$(collect(_WORKBENCH_SERIALIZED_COMPUTE_BACKENDS))."
    ))
    return Symbol(key)
end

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
        p_min=_as_float(data["p_min"]),
        p_max=_as_float(data["p_max"]),
        ds=_as_float(data["ds"]),
        dsmax=_as_float(data["dsmax"]),
        dsmin=_as_float(data["dsmin"]),
        max_steps=_as_int(data["max_steps"]),
        newton_tol=_as_float(data["newton_tol"]),
        newton_max_iter=_as_int(data["newton_max_iter"]),
        detect_bifurcation=_as_int(data["detect_bifurcation"]),
        param_index=_as_int(data["param_index"]),
        linked_param_indices=_as_int_vector(data["linked_param_indices"], Int[]),
        a=_as_float(data["a"]),
        detect_fold=_as_bool(data["detect_fold"]),
        save_sol_every_step=_as_int(data["save_sol_every_step"]),
        ode_jacobian_method=Symbol(_as_string(data["ode_jacobian_method"], ""))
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
        source=_as_string(data["source"], ""),
        notes=[String(item) for item in data["notes"]],
        metadata=_jsonish_dict(data["metadata"])
    )
    entry.id = _as_string(data["id"], "")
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
        _as_string(data["id"], ""),
        _as_string(data["label"], ""),
        WorkbenchBranchEntry[_deserialize_branch_entry(entry) for entry in data["branches"]],
        _deserialize_timestamp(data["createdAt"]),
        Dict{String, Any}[_jsonish_dict(item) for item in data["refinementSummary"]]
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
        "timestamp" => _serialize_timestamp(result.timestamp),
        "lyapunovMethod" => String(result.lyapunov_method)
    )
end

function _deserialize_lyapunov_diagram_result(data::AbstractDict{<:AbstractString, <:Any})
    LyapunovDiagramResult(
        Float64[_as_float(v) for v in data["params"]],
        Float64[_as_float(v) for v in data["exponents"]],
        Symbol[Symbol(_as_string(v, "")) for v in data["classifications"]],
        Symbol[Symbol(_as_string(v, "")) for v in data["estimationStatuses"]],
        Int[_as_int(v) for v in data["sampleCounts"]],
        _as_float(data["neutralTolerance"]),
        _as_string(data["systemName"], ""),
        Symbol(_as_string(data["paramName"], "")),
        _deserialize_timestamp(data["timestamp"]),
        _deserialize_lyapunov_method(get(data, "lyapunovMethod", "two_trajectory"))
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
    rows = [Float64[_as_float(v) for v in row] for row in data["convergence"]]
    ncols = isempty(rows) ? 0 : length(first(rows))
    convergence = Matrix{Float64}(undef, length(rows), ncols)
    for (i, row) in enumerate(rows)
        length(row) == ncols || error("Serialized Lyapunov spectrum convergence rows must share one width.")
        convergence[i, :] = row
    end
    LyapunovSpectrumResult(
        Float64[_as_float(v) for v in data["exponents"]],
        convergence,
        Symbol(_as_string(data["estimationStatus"], "")),
        _as_int(data["sampleCount"]),
        _as_float(data["totalTime"]),
        Symbol(_as_string(data["kind"], "")),
        Float64[_as_float(v) for v in data["params"]],
        _as_string(data["systemName"], ""),
        _deserialize_timestamp(data["timestamp"])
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
        "icTemplate" => copy(result.ic_template),
        "computeBackend" => String(result.compute_backend)
    )
end

function _deserialize_basins_result(data::AbstractDict{<:AbstractString, <:Any})
    BasinsResult(
        Float64[_as_float(v) for v in data["xGrid"]],
        Float64[_as_float(v) for v in data["yGrid"]],
        _deserialize_int_grid(data["periodicity"]),
        _as_float(data["bifParam"]),
        _as_int(data["maxPeriod"]),
        _as_string(data["systemName"], ""),
        _deserialize_timestamp(data["timestamp"]),
        _as_int(data["xIndex"]),
        _as_int(data["yIndex"]),
        Float64[_as_float(v) for v in data["icTemplate"]];
        compute_backend=_workbench_deserialize_compute_backend(data)
    )
end

function _deserialize_int_grid(raw)
    raw isa AbstractMatrix || error(
        "Serialized integer grid must be a matrix, got $(typeof(raw)).")
    return map(value -> Int(_as_int(value)), raw)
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
        "timestamp" => _serialize_timestamp(result.timestamp),
        "computeBackend" => String(result.compute_backend),
        "lyapunovMethod" => String(_lyapunov_field_method(result)),
        "normalization" => String(_lyapunov_field_normalization(result))
    )
end

const _VALID_LYAPUNOV_METHODS = ("variational", "two_trajectory")

function _deserialize_lyapunov_method(raw)
    method = _as_string(raw, "two_trajectory")
    method in _VALID_LYAPUNOV_METHODS || error(
        "Unknown serialized Lyapunov method $(repr(method)); expected one of $(_VALID_LYAPUNOV_METHODS).")
    return Symbol(method)
end

const _VALID_NORMALIZATIONS = ("flow_time", "per_return", "per_iteration", "unspecified")

function _deserialize_lyapunov_field_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = data["paramNames"]
    # Backward compatibility: older results may lack lyapunovMethod/normalization; default to
    # two_trajectory/unspecified so they are not guessed as the newer variational path.
    lyapunov_method = _deserialize_lyapunov_method(get(data, "lyapunovMethod", "two_trajectory"))
    raw_norm = _as_string(get(data, "normalization", "unspecified"), "unspecified")
    raw_norm in _VALID_NORMALIZATIONS || error(
        "Unknown serialized Lyapunov normalization $(repr(raw_norm)); expected one of $(_VALID_NORMALIZATIONS).")
    normalization = Symbol(raw_norm)
    return _workbench_lyapunov_field_result(
        Float64[_as_float(v) for v in data["aGrid"]],
        Float64[_as_float(v) for v in data["bGrid"]],
        _matrix_from_rows(data["exponents"], Float64),
        _deserialize_int_grid(data["classificationStatusCodes"]),
        _deserialize_int_grid(data["estimationStatusCodes"]),
        _deserialize_int_grid(data["sampleCounts"]),
        _as_float(data["neutralTolerance"]),
        _as_string(data["systemName"], ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        _deserialize_timestamp(data["timestamp"]);
        compute_backend=_workbench_deserialize_compute_backend(data),
        lyapunov_method=lyapunov_method,
        normalization=normalization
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
        "lyapunov" => isnothing(result.lyapunov) ? nothing : _serialize_lyapunov_field_result(result.lyapunov),
        "computeBackend" => String(result.compute_backend)
    )
end

function _deserialize_map_result(data::AbstractDict{<:AbstractString, <:Any})
    param_names = data["paramNames"]
    lyapunov_raw = data["lyapunov"]
    BifurcationMapResult(
        Float64[_as_float(v) for v in data["aGrid"]],
        Float64[_as_float(v) for v in data["bGrid"]],
        _deserialize_int_grid(data["periodicity"]),
        _as_int(data["maxPeriod"]),
        _as_string(data["systemName"], ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        _deserialize_timestamp(data["timestamp"]);
        lyapunov=lyapunov_raw isa AbstractDict ? _deserialize_lyapunov_field_result(lyapunov_raw) : nothing,
        compute_backend=_workbench_deserialize_compute_backend(data)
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
    rows isa AbstractVector || error(
        "Serialized floating-point grid must be a matrix or a list of rows, got $(typeof(rows)).")
    isempty(rows) && return Matrix{T}(undef, 0, 0)
    all(row -> row isa AbstractVector, rows) || error(
        "Serialized floating-point grid rows must be lists.")
    width = length(first(rows))
    all(row -> length(row) == width, rows) || error(
        "Serialized floating-point grid rows must share one width.")
    return T.(reduce(vcat, [reshape(T[_as_float(v) for v in row], 1, :) for row in rows]))
end

function _deserialize_phase_portrait_result(data::AbstractDict{<:AbstractString, <:Any})
    trajectory = _matrix_from_rows(data["trajectory"], Float64)
    poincare_points = _matrix_from_rows(data["poincarePoints"], Float64)
    state_names = Symbol[Symbol(_as_string(v, "")) for v in data["stateNames"]]
    PhasePortraitResult(
        Float64[_as_float(v) for v in data["t"]],
        trajectory,
        poincare_points,
        Float64[_as_float(v) for v in data["params"]],
        _as_string(data["systemName"], ""),
        state_names,
        _deserialize_timestamp(data["timestamp"])
    )
end

function _deserialize_power_spectrum_result(data::AbstractDict{<:AbstractString, <:Any})
    PowerSpectrumResult(
        Float64[_as_float(v) for v in data["t"]],
        Float64[_as_float(v) for v in data["signal"]],
        Float64[_as_float(v) for v in data["frequency"]],
        Float64[_as_float(v) for v in data["power"]],
        Float64[_as_float(v) for v in data["params"]],
        _as_int(data["stateIndex"]),
        _as_string(data["systemName"], ""),
        _deserialize_timestamp(data["timestamp"])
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
    param_names = data["paramNames"]
    Codim2CurveResult(
        Float64[_as_float(v) for v in data["primaryValues"]],
        Float64[_as_float(v) for v in data["secondaryValues"]],
        BitVector(Bool[_as_bool(v) for v in data["validMask"]]),
        [Float64[_as_float(v) for v in row] for row in data["rawCandidates"]],
        Symbol[Symbol(_as_string(v, "")) for v in data["candidateSources"]],
        Symbol[Symbol(_as_string(v, "")) for v in data["sliceStatuses"]],
        String[_as_string(v, "") for v in data["sliceMessages"]],
        Int[_as_int(v) for v in data["slicePointCounts"]],
        Int[_as_int(v) for v in data["sliceSpecialPointCounts"]],
        Symbol(_as_string(data["bifurcationKind"], "")),
        _as_int(data["period"]),
        _as_string(data["systemName"], ""),
        (Symbol(_as_string(first(param_names), "a")), Symbol(_as_string(last(param_names), "b"))),
        Symbol(_as_string(data["engine"], "")),
        _as_float(data["trackingAnchor"]),
        _as_float(data["trackingTolerance"]),
        _deserialize_timestamp(data["timestamp"])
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
        map_points = session.data["map_special_points"]
        border_points = session.data["border_collision_points"]
        map_points isa AbstractDict || error(
            "Continuation map special points must be keyed by branch id.")
        border_points isa AbstractDict || error(
            "Continuation border-collision points must be keyed by branch id.")
        return Dict(
            "map_special_points" => map_points,
            "border_collision_points" => border_points,
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
        )
    elseif session.analysis_type == "atlas"
        map_points = session.data["map_special_points"]
        border_points = session.data["border_collision_points"]
        map_points isa AbstractDict || error(
            "Atlas map special points must be keyed by branch id.")
        border_points isa AbstractDict || error(
            "Atlas border-collision points must be keyed by branch id.")
        return Dict(
            "brute_force" => _serialize_bruteforce_result(session.data["brute_force"]),
            "atlas_result" => _serialize_atlas_result(session.data["atlas_result"]),
            "cont_config" => _serialize_continuation_config(session.data["cont_config"]),
            "search_min" => copy(session.data["search_min"]),
            "search_max" => copy(session.data["search_max"]),
            "periods" => copy(session.data["periods"]),
            "map_special_points" => map_points,
            "border_collision_points" => border_points,
            "enrichment" => _plain(get(session.data, "enrichment", Dict{String, Any}(
                "mode" => "eager",
                "status" => "complete",
                "revision" => 1,
            ))),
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
        orbit_branch = session.data["orbit_branch"]
        orbit_branch isa AbstractDict || error(
            "Collocation session data must contain a dictionary orbit branch.")
        return Dict("orbit_branch" => orbit_branch)
    elseif session.analysis_type == "homoclinic"
        branch = session.data["homoclinic_branch"]
        branch isa AbstractDict || error(
            "Homoclinic session data must contain a dictionary branch payload.")
        return Dict(
            "homoclinic_branch" => branch,
            "source_session_id" => _as_string(
                session.data["source_session_id"], ""),
        )
    elseif session.analysis_type == "lyapunov_field"
        return Dict(
            "lyapunov_field" => _serialize_lyapunov_field_result(session.data["lyapunov_field"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "codim2_curves"
        return Dict(
            "bifurcation_map" => _serialize_map_result(session.data["bifurcation_map"]),
            "codim2_curves" => [_serialize_codim2_item(item) for item in session.data["codim2_curves"]],
            "codim2_special_points" => [[_serialize_codim2_special_point(pt)
                                          for pt in pts]
                                         for pts in session.data["codim2_special_points"]],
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
    elseif session.analysis_type == "filippov_grazing"
        d = Dict{String, Any}(
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
        )
        if haskey(session.data, "filippov_locus")
            d["filippov_locus"] = _serialize_filippov_grazing_locus_result(session.data["filippov_locus"])
        else
            d["filippov_grazing"] = _serialize_filippov_grazing_result(session.data["filippov_grazing"])
        end
        return d
    elseif session.analysis_type == "skeleton"
        return Dict("skeleton" => _plain(session.data["skeleton"]), "skeleton_param" => session.data["skeleton_param"])
    elseif session.analysis_type == "basins"
        return Dict(
            "basins" => _serialize_basins_result(session.data["basins"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
    elseif session.analysis_type == "bifurcation_map"
        d = Dict(
            "bifurcation_map" => _serialize_map_result(session.data["bifurcation_map"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}()))
        )
        if haskey(session.data, "adaptive_map") && session.data["adaptive_map"] isa AdaptiveMapResult
            d["adaptive_map"] = _serialize_adaptive_map_result(session.data["adaptive_map"])
        end
        if haskey(session.data, "mode_assimilation") &&
           session.data["mode_assimilation"] isa ModeSequenceAlignment
            d["mode_assimilation"] =
                _serialize_mode_sequence_alignment(session.data["mode_assimilation"])
        end
        if haskey(session.data, "hardware_acceptance") &&
           session.data["hardware_acceptance"] isa HardwareAcceptanceResult
            d["hardware_acceptance"] =
                _serialize_hardware_acceptance_result(session.data["hardware_acceptance"])
        end
        return d
    elseif session.analysis_type == "branch_reachability"
        return Dict(
            "branch_reachability" => _serialize_branch_reachability_result(session.data["branch_reachability"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
            "source_session_id" => _as_string(session.data["source_session_id"], "")
        )
    elseif session.analysis_type == "tolerance_map"
        return Dict(
            "tolerance_map" => _serialize_tolerance_map_result(session.data["tolerance_map"]),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
            "source_session_id" => _as_string(session.data["source_session_id"], "")
        )
    elseif session.analysis_type == "robust_chaos"
        cert = get(session.data, "robust_chaos_certificate", nothing)
        evidence = get(session.data, "robust_chaos_evidence", nothing)
        atlas_snapshot = get(session.data, "robust_chaos_atlas_snapshot", nothing)
        cont_config = get(session.data, "robust_chaos_cont_config", nothing)
        cert isa RobustChaosCertificate || error(
            "Robust-chaos session is missing its certificate.")
        evidence isa RobustChaosEvidence || error(
            "Robust-chaos session is missing its evidence bundle.")
        atlas_snapshot isa WorkbenchSnapshot || error(
            "Robust-chaos session is missing its atlas snapshot.")
        cont_config isa ContinuationConfig || error(
            "Robust-chaos session is missing its continuation config.")
        d = Dict{String, Any}(
            "robust_chaos_certificate" => _serialize_robust_chaos_certificate(cert),
            "robust_chaos_evidence" => _serialize_robust_chaos_evidence(evidence),
            "robust_chaos_atlas_snapshot" => _serialize_snapshot(atlas_snapshot),
            "robust_chaos_cont_config" => _serialize_continuation_config(cont_config),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
        )
        if haskey(session.data, "mode_assimilation") &&
           session.data["mode_assimilation"] isa ModeSequenceAlignment
            d["mode_assimilation"] =
                _serialize_mode_sequence_alignment(session.data["mode_assimilation"])
        end
        if haskey(session.data, "hardware_acceptance") &&
           session.data["hardware_acceptance"] isa HardwareAcceptanceResult
            d["hardware_acceptance"] =
                _serialize_hardware_acceptance_result(session.data["hardware_acceptance"])
        end
        return d
    elseif session.analysis_type == "robust_chaos_region"
        result = get(session.data, "robust_chaos_region_result", nothing)
        _is_robust_chaos_region_result(result) || error(
            "Robust-chaos region session is missing its result.")
        d = Dict{String, Any}(
            "robust_chaos_region_result" => _serialize_robust_chaos_region_result(result),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
        )
        if haskey(session.data, "mode_assimilation") &&
           session.data["mode_assimilation"] isa ModeSequenceAlignment
            d["mode_assimilation"] =
                _serialize_mode_sequence_alignment(session.data["mode_assimilation"])
        end
        if haskey(session.data, "hardware_acceptance") &&
           session.data["hardware_acceptance"] isa HardwareAcceptanceResult
            d["hardware_acceptance"] =
                _serialize_hardware_acceptance_result(session.data["hardware_acceptance"])
        end
        return d
    elseif session.analysis_type == "chaos_design"
        result = get(session.data, "chaos_design_result", nothing)
        result isa ChaosDesignResult || error(
            "Chaos-design session '$(session.id)' (analysis_type=$(session.analysis_type)) " *
            "is missing its result.")
        return Dict{String, Any}(
            "chaos_design_result" => _serialize_chaos_design_result(result),
            "diagnostics" => _plain(get(session.data, "diagnostics", Dict{String, Any}())),
        )
    end
    error("Unsupported workbench analysis type '$(session.analysis_type)'.")
end

function _deserialize_keyed_point_sets(raw_sets, label::AbstractString)
    raw_sets isa AbstractDict || error(
        "Serialized $label must be a dictionary keyed by branch id.")
    for (branch_id, branch_set) in pairs(raw_sets)
        branch_id isa AbstractString || error(
            "Serialized $label branch ids must be strings.")
        branch_set isa AbstractVector || error(
            "Serialized $label set for branch '$branch_id' must be a list.")
        all(point -> point isa AbstractDict, branch_set) || error(
            "Serialized $label set for branch '$branch_id' contains a non-dictionary point.")
    end
    if raw_sets isa Dict{String, Any}
        return raw_sets
    end
    return Dict{String, Any}(String(branch_id) => branch_set
                             for (branch_id, branch_set) in pairs(raw_sets))
end

_deserialize_map_special_points(raw_sets) =
    _deserialize_keyed_point_sets(raw_sets, "map special points")
_deserialize_border_collision_points(raw_sets) =
    _deserialize_keyed_point_sets(raw_sets, "border-collision points")

function _deserialize_session_data(analysis_type::String, data::AbstractDict{<:AbstractString, <:Any})
    if analysis_type == "continuation"
        return Dict{String, Any}(
            "map_special_points" => _deserialize_map_special_points(data["map_special_points"]),
            "border_collision_points" => _deserialize_border_collision_points(data["border_collision_points"]),
            "diagnostics" => _jsonish_dict(data["diagnostics"]),
        )
    elseif analysis_type == "atlas"
        brute_force = _deserialize_bruteforce_result(data["brute_force"])
        atlas_result = _deserialize_atlas_result(_jsonish_dict(data["atlas_result"]); brute_force=brute_force)
        map_special_points = _deserialize_map_special_points(data["map_special_points"])
        enrichment = if haskey(data, "enrichment")
            _jsonish_dict(data["enrichment"])
        elseif isempty(map_special_points)
            Dict{String, Any}(
                "mode" => "background",
                "status" => "pending",
                "revision" => 0,
            )
        else
            Dict{String, Any}(
                "mode" => "eager",
                "status" => "complete",
                "revision" => 1,
            )
        end
        if get(enrichment, "status", "") == "running"
            # A serialized task cannot survive process/session reload. Restart
            # from the last committed enrichment revision instead of leaving
            # the client polling a worker that no longer exists.
            enrichment["status"] = "pending"
            enrichment["startedAt"] = nothing
            enrichment["completedBranchCount"] = 0
        end
        return Dict(
            "brute_force" => brute_force,
            "atlas_result" => atlas_result,
            "cont_config" => _deserialize_continuation_config(_jsonish_dict(data["cont_config"])),
            "search_min" => _as_float_vector(data["search_min"], Float64[]),
            "search_max" => _as_float_vector(data["search_max"], Float64[]),
            "periods" => _as_int_vector(data["periods"], Int[]),
            "map_special_points" => map_special_points,
            "border_collision_points" => _deserialize_border_collision_points(data["border_collision_points"]),
            "enrichment" => enrichment,
            "coverage_summary" => _jsonish_dict(data["coverage_summary"]),
            "diagnostics" => _jsonish_dict(data["diagnostics"])
        )
    elseif analysis_type == "brute_force"
        return Dict(
            "brute_force" => _deserialize_bruteforce_result(data["brute_force"]),
            "diagnostics" => _jsonish_dict(data["diagnostics"])
        )
    elseif analysis_type == "lyapunov_diagram"
        return Dict("lyapunov_diagram" => _deserialize_lyapunov_diagram_result(data["lyapunov_diagram"]))
    elseif analysis_type == "lyapunov_spectrum"
        return Dict("lyapunov_spectrum" => _deserialize_lyapunov_spectrum_result(data["lyapunov_spectrum"]))
    elseif analysis_type == "collocation"
        orbit_branch = data["orbit_branch"]
        orbit_branch isa AbstractDict || error(
            "Serialized collocation session must contain a dictionary orbit branch.")
        return Dict("orbit_branch" => orbit_branch)
    elseif analysis_type == "homoclinic"
        branch = data["homoclinic_branch"]
        branch isa AbstractDict || error(
            "Serialized homoclinic session must contain a dictionary branch payload.")
        return Dict(
            "homoclinic_branch" => branch,
            "source_session_id" => _as_string(data["source_session_id"], ""),
        )
    elseif analysis_type == "lyapunov_field"
        return Dict(
            "lyapunov_field" => _deserialize_lyapunov_field_result(data["lyapunov_field"]),
            "diagnostics" => _jsonish_dict(data["diagnostics"])
        )
    elseif analysis_type == "codim2_curves"
        raw_sps = data["codim2_special_points"]
        special_points_per_curve = [Vector{Codim2SpecialPoint}([_deserialize_codim2_special_point(pt) for pt in curve_pts])
                                     for curve_pts in raw_sps]
        return Dict(
            "bifurcation_map" => _deserialize_map_result(data["bifurcation_map"]),
            "codim2_curves" => [_deserialize_codim2_item(item) for item in data["codim2_curves"]],
            "codim2_special_points" => special_points_per_curve,
            "diagnostics" => _jsonish_dict(data["diagnostics"])
        )
    elseif analysis_type == "phase_portrait"
        return Dict("phase_portrait" => _deserialize_phase_portrait_result(data["phase_portrait"]))
    elseif analysis_type == "power_spectrum"
        return Dict(
            "power_spectrum" => PowerSpectrumResult[_deserialize_power_spectrum_result(item) for item in data["power_spectrum"]],
            "spectrum_param_name" => Symbol(_as_string(data["spectrum_param_name"], "")),
            "spectrum_param_values" => Float64[_as_float(v) for v in data["spectrum_param_values"]]
        )
    elseif analysis_type == "filippov_grazing"
        d = Dict{String, Any}(
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}())),
        )
        if haskey(data, "filippov_locus")
            d["filippov_locus"] = _deserialize_filippov_grazing_locus_result(
                _jsonish_dict(data["filippov_locus"]))
        else
            d["filippov_grazing"] = _deserialize_filippov_grazing_result(
                _jsonish_dict(data["filippov_grazing"]))
        end
        return d
    elseif analysis_type == "skeleton"
        return Dict(
            "skeleton" => [_jsonish_dict(item) for item in data["skeleton"]],
            "skeleton_param" => _as_float(data["skeleton_param"]))
    elseif analysis_type == "basins"
        return Dict(
            "basins" => _deserialize_basins_result(data["basins"]),
            "diagnostics" => _jsonish_dict(data["diagnostics"])
        )
    elseif analysis_type == "bifurcation_map"
        d = Dict(
            "bifurcation_map" => _deserialize_map_result(data["bifurcation_map"]),
            "diagnostics" => _jsonish_dict(data["diagnostics"])
        )
        if haskey(data, "adaptive_map") && data["adaptive_map"] isa AbstractDict
            d["adaptive_map"] = _deserialize_adaptive_map_result(_jsonish_dict(data["adaptive_map"]))
        end
        if haskey(data, "mode_assimilation") && data["mode_assimilation"] isa AbstractDict
            d["mode_assimilation"] = _deserialize_mode_sequence_alignment(
                _jsonish_dict(data["mode_assimilation"]))
        end
        if haskey(data, "hardware_acceptance") && data["hardware_acceptance"] isa AbstractDict
            d["hardware_acceptance"] = _deserialize_hardware_acceptance_result(
                _jsonish_dict(data["hardware_acceptance"]))
        end
        return d
    elseif analysis_type == "branch_reachability"
        return Dict(
            "branch_reachability" => _deserialize_branch_reachability_result(_jsonish_dict(data["branch_reachability"])),
            "diagnostics" => _jsonish_dict(data["diagnostics"]),
            "source_session_id" => _as_string(data["source_session_id"], "")
        )
    elseif analysis_type == "tolerance_map"
        return Dict(
            "tolerance_map" => _deserialize_tolerance_map_result(_jsonish_dict(data["tolerance_map"])),
            "diagnostics" => _jsonish_dict(data["diagnostics"]),
            "source_session_id" => _as_string(data["source_session_id"], "")
        )
    elseif analysis_type == "robust_chaos"
        evidence = _deserialize_robust_chaos_evidence(
            _jsonish_dict(data["robust_chaos_evidence"]))
        d = Dict{String, Any}(
            "robust_chaos_certificate" => evidence.certificate,
            "robust_chaos_evidence" => evidence,
            "robust_chaos_atlas_snapshot" => _deserialize_snapshot(
                _jsonish_dict(data["robust_chaos_atlas_snapshot"])),
            "robust_chaos_cont_config" => _deserialize_continuation_config(
                _jsonish_dict(data["robust_chaos_cont_config"])),
            "diagnostics" => _jsonish_dict(data["diagnostics"]),
        )
        if haskey(data, "mode_assimilation") && data["mode_assimilation"] isa AbstractDict
            d["mode_assimilation"] = _deserialize_mode_sequence_alignment(
                _jsonish_dict(data["mode_assimilation"]))
        end
        if haskey(data, "hardware_acceptance") && data["hardware_acceptance"] isa AbstractDict
            d["hardware_acceptance"] = _deserialize_hardware_acceptance_result(
                _jsonish_dict(data["hardware_acceptance"]))
        end
        return d
    elseif analysis_type == "robust_chaos_region"
        d = Dict{String, Any}(
            "robust_chaos_region_result" => _deserialize_robust_chaos_region_result(
                _jsonish_dict(data["robust_chaos_region_result"])),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}())),
        )
        if haskey(data, "mode_assimilation") && data["mode_assimilation"] isa AbstractDict
            d["mode_assimilation"] = _deserialize_mode_sequence_alignment(
                _jsonish_dict(data["mode_assimilation"]))
        end
        if haskey(data, "hardware_acceptance") && data["hardware_acceptance"] isa AbstractDict
            d["hardware_acceptance"] = _deserialize_hardware_acceptance_result(
                _jsonish_dict(data["hardware_acceptance"]))
        end
        return d
    elseif analysis_type == "chaos_design"
        return Dict{String, Any}(
            "chaos_design_result" => _deserialize_chaos_design_result(
                _jsonish_dict(data["chaos_design_result"])),
            "diagnostics" => _jsonish_dict(get(data, "diagnostics", Dict{String, Any}())),
        )
    end
    error("Unsupported serialized workbench analysis type '$analysis_type'.")
end

function _serialize_workbench_session(session::WorkbenchSession)
    Dict(
        "format" => _WORKBENCH_SESSION_FORMAT,
        "history_storage" => "inline",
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
    branch_count = _as_int(manifest_entry["branchCount"])
    sidecar = _as_string(manifest_entry["sidecarFile"], "")
    label = _as_string(manifest_entry["label"], "")
    snap_id = _as_string(manifest_entry["id"], "")
    created_at = _deserialize_timestamp(manifest_entry["createdAt"])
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
    main["history_storage"] = "sidecar"
    return main
end

function _deserialize_workbench_session(data::AbstractDict{<:AbstractString, <:Any})
    format = _as_string(get(data, "format", ""), "")
    format == _WORKBENCH_SESSION_FORMAT || error(
        "Unsupported workbench session format '$format'; expected '$(_WORKBENCH_SESSION_FORMAT)'.")
    import_source = _jsonish_dict(data["import_source"])
    !isempty(import_source) && _ensure_imported_spec(import_source)
    system_key = _as_string(data["system_key"], "")
    system_options = _jsonish_dict(data["system_options"])
    sys, resolved_options = _instantiate_workbench_system(system_key, system_options)
    history_storage = _as_string(get(data, "history_storage", ""), "")
    history = if history_storage == "sidecar"
        manifest = data["history_manifest"]
        manifest isa AbstractVector || error(
            "Sidecar session history_manifest must be a list.")
        WorkbenchSnapshot[_lazy_history_snapshot(_jsonish_dict(entry)) for entry in manifest]
    elseif history_storage == "inline"
        raw_history = data["history"]
        raw_history isa AbstractVector || error("Inline session history must be a list.")
        WorkbenchSnapshot[_deserialize_snapshot(snapshot) for snapshot in raw_history]
    else
        error("Unsupported workbench history storage '$history_storage'.")
    end
    WorkbenchSession(
        _as_string(data["id"], ""),
        _as_string(data["analysis_type"], ""),
        system_key,
        _as_string(data["system_label"], ""),
        sys,
        resolved_options,
        import_source,
        _as_float_vector(data["base_params"], Float64[]),
        _jsonish_dict(data["run_config"]),
        _deserialize_session_data(_as_string(data["analysis_type"], ""), data["data"]),
        history,
        isnothing(data["current_snapshot"]) ? nothing : _deserialize_snapshot(data["current_snapshot"]),
        isnothing(data["preview_snapshot"]) ? nothing : _deserialize_snapshot(data["preview_snapshot"]),
        data["saved_file"],
        _as_float(data["analysis_runtime_ms"]),
        _as_float(data["preview_runtime_ms"]),
        data["log_file"],
        data["result_file"],
        data["cache_key"],
        _as_bool(data["cache_hit"]),
        _jsonish_dict(data["ui_state"])
    )
end

function _workbench_result_payload(session::WorkbenchSession, file_path::String)
    payload = _serialize_workbench_session(session)
    payload["saved_file"] = nothing
    payload["log_file"] = nothing
    payload["result_file"] = file_path
    payload["cache_hit"] = false
    return payload
end

function _write_workbench_result(session::WorkbenchSession, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    payload = _workbench_result_payload(session, file_path)
    jldsave(file_path; session=payload)
    return file_path
end

function _write_workbench_result_payload_atomic(payload::AbstractDict, file_path::String)
    dir = dirname(file_path)
    !isempty(dir) && !isdir(dir) && mkpath(dir)
    tmp_path = string(file_path, ".tmp.", Base.Libc.getpid(), ".", rand(UInt32))
    try
        jldsave(tmp_path; session=payload)
        mv(tmp_path, file_path; force=true)
    catch
        isfile(tmp_path) && rm(tmp_path; force=true)
        rethrow()
    end
    return filesize(file_path)
end

_workbench_display_cache_path(result_file::AbstractString) =
    string(result_file, ".display-cache")

function _write_workbench_display_cache_atomic(
    plot::AbstractDict,
    result_file::String,
    snapshot_id::Union{Nothing, String},
    enrichment_revision::Int,
)
    file_path = _workbench_display_cache_path(result_file)
    tmp_path = string(file_path, ".tmp.", Base.Libc.getpid(), ".", rand(UInt32))
    try
        jldsave(
            tmp_path;
            format="workbench-display-v1",
            snapshot_id=snapshot_id,
            enrichment_revision=enrichment_revision,
            plot=plot,
        )
        mv(tmp_path, file_path; force=true)
    catch
        isfile(tmp_path) && rm(tmp_path; force=true)
        rethrow()
    end
    return filesize(file_path)
end

function _store_workbench_display_cache!(
    session::WorkbenchSession,
    plot::AbstractDict;
    async::Bool=false,
)
    session.data["_display_plot_payload"] = plot
    target = session.result_file
    isnothing(target) && return nothing
    snapshot_id = isnothing(session.current_snapshot) ? nothing : session.current_snapshot.id
    enrichment = get(session.data, "enrichment", Dict{String, Any}())
    enrichment_revision = enrichment isa AbstractDict ?
        _as_int(get(enrichment, "revision", 0), 0) : 0
    if async
        let cached_plot = deepcopy(plot),
                result_file = target,
                cached_snapshot_id = snapshot_id,
                cached_enrichment_revision = enrichment_revision,
                log_file = session.log_file
            Threads.@spawn try
                _write_workbench_display_cache_atomic(
                    cached_plot,
                    result_file,
                    cached_snapshot_id,
                    cached_enrichment_revision,
                )
            catch err
                isnothing(log_file) || _append_workbench_log(
                    log_file,
                    "Display cache persistence failed: $(sprint(showerror, err))",
                )
            end
        end
    else
        _write_workbench_display_cache_atomic(
            plot,
            target,
            snapshot_id,
            enrichment_revision,
        )
    end
    return nothing
end

function _invalidate_workbench_display_cache!(session::WorkbenchSession; remove_file::Bool=false)
    pop!(session.data, "_display_plot_payload", nothing)
    if remove_file && !isnothing(session.result_file)
        file_path = _workbench_display_cache_path(session.result_file)
        isfile(file_path) && rm(file_path; force=true)
    end
    return nothing
end

function _write_workbench_result_atomic(session::WorkbenchSession, file_path::String)
    payload = _workbench_result_payload(session, file_path)
    return _write_workbench_result_payload_atomic(payload, file_path)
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
    display_file = _workbench_display_cache_path(file_path)
    if isfile(display_file)
        try
            display = JLD2.load(display_file)
            expected_snapshot_id = isnothing(session.current_snapshot) ?
                nothing : session.current_snapshot.id
            enrichment = get(session.data, "enrichment", Dict{String, Any}())
            expected_revision = enrichment isa AbstractDict ?
                _as_int(get(enrichment, "revision", 0), 0) : 0
            if get(display, "format", "") == "workbench-display-v1" &&
                    get(display, "snapshot_id", nothing) == expected_snapshot_id &&
                    _as_int(get(display, "enrichment_revision", -1), -1) == expected_revision
                raw_plot = get(display, "plot", nothing)
                raw_plot isa AbstractDict &&
                    (session.data["_display_plot_payload"] = _jsonish_dict(raw_plot))
            end
        catch err
            isnothing(log_file) || _append_workbench_log(
                log_file,
                "WARNING: Failed to load display cache '$display_file': $(sprint(showerror, err))",
            )
        end
    end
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
# safe subset.
const _WORKBENCH_SESSION_NAME_RE = r"^[A-Za-z0-9][A-Za-z0-9 ._-]{0,79}$"

function _workbench_session_path_for_name(name::AbstractString)
    trimmed = strip(name)
    occursin(_WORKBENCH_SESSION_NAME_RE, trimmed) ||
        error("Session names may use letters, digits, spaces, dots, underscores, and dashes (max 80 characters).")
    file = string(trimmed, ".jld2")
    occursin(_HISTORY_SIDECAR_RE, file) && error("This session name is reserved for history files.")
    return joinpath(_workbench_session_dir(), file)
end

_workbench_session_sidecar_path(file_path::AbstractString) = string(file_path, ".meta.json")

_path_inside(file_path::AbstractString, dir::AbstractString) =
    startswith(abspath(file_path), joinpath(abspath(dir), ""))

_path_inside_session_dir(file_path::AbstractString) = _path_inside(file_path, _workbench_session_dir())

const _HISTORY_SIDECAR_RE = r"\.history\.[0-9a-f-]{36}\.jld2$"

"""Write the cheap-listing metadata next to a saved session so `GET
/api/sessions` never has to open JLD2 files. Only written for files inside the
session directory."""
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
        endswith(file, ".jld2") && !occursin(_HISTORY_SIDECAR_RE, file) || continue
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
    name = first(splitext(basename(file_path)))
    history_files = filter(readdir(dirname(abspath(file_path)); join=true)) do path
        file = basename(path)
        occursin(_HISTORY_SIDECAR_RE, file) && replace(file, _HISTORY_SIDECAR_RE => "") == name
    end
    _keep_open_history!(history_files)
    # The session file goes last, so that a delete that fails can be repeated.
    foreach(path -> rm(path; force=true), history_files)
    rm(_workbench_session_sidecar_path(file_path); force=true)
    rm(_workbench_display_cache_path(file_path); force=true)
    rm(file_path)
    return nothing
end

"""Read history that open sessions still need from `files` into memory."""
function _keep_open_history!(files::Vector{String})
    lock(_WORKBENCH_LOCK) do
        for session in values(_WORKBENCH_SESSIONS), snapshot in session.history
            lazy_meta = _lazy_history_metadata(snapshot)
            isnothing(lazy_meta) && continue
            file = abspath(lazy_meta["sidecarFile"])
            file in files || continue
            try
                _hydrate_history_snapshot!(snapshot)
            catch err
                @warn "Cannot read the history file '$file' of an open session." exception=err
            end
        end
    end
    return nothing
end

function _load_workbench_session(file_path::String)
    raw = JLD2.load(file_path, "session")
    session = _deserialize_workbench_session(raw)
    session.id = string(uuid4())
    session.saved_file = file_path
    # Stored paths are not valid after a move or on another computer.
    result_file = session.result_file
    if isnothing(result_file) || !(_path_inside(result_file, _workbench_result_dir()) || _path_inside_session_dir(result_file))
        session.result_file = file_path
    end
    for snapshot in session.history
        lazy_meta = _lazy_history_metadata(snapshot)
        own_file = _history_sidecar_path(file_path, snapshot.id)
        !isnothing(lazy_meta) && isfile(own_file) && (lazy_meta["sidecarFile"] = own_file)
    end
    _ensure_session_log_file!(session, "Loaded session from $(file_path).")
    return session
end

"""
Give a loaded session a log file: the stored one if it is in the log folder, otherwise a new one
(result caches store none, and a session from another computer has a path that is not valid here).
`provenance` is added as the next log line.
"""
function _ensure_session_log_file!(session::WorkbenchSession, provenance::AbstractString)
    if isnothing(session.log_file) || !_path_inside(session.log_file, _workbench_log_dir())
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
    _invalidate_workbench_display_cache!(session; remove_file=true)
    deleteat!(session.history, idx)
    session.preview_snapshot = nothing
    session.preview_runtime_ms = 0.0
    _prune_session_trace_cache!(session)
    return session
end
