const _MODE_SEQUENCE_CSV_MAX_BYTES = 1_000_000
const _MODE_ACCEPTANCE_EDGE_POLICIES = Dict(
    "ignore" => :ignore,
    "censored" => :censored,
    "boundary" => :boundary,
)
const _MODE_ACCEPTANCE_CERT_VERDICTS = Dict(
    "certified" => :certified,
    "fragile" => :fragile,
    "inconclusive" => :inconclusive,
    "pass" => :pass,
    "fail" => :fail,
)

function _mode_acceptance_symbol(value, mapping::AbstractDict{String, Symbol},
                                 label::AbstractString, default::AbstractString)
    key = _as_string(value, default)
    symbol = get(mapping, key, nothing)
    isnothing(symbol) && throw(ArgumentError(
        "Hardware acceptance $label must be one of " *
        "$(join(sort(collect(keys(mapping))), ", ")); got $(repr(key))."))
    return symbol
end

function _mode_transition_view(transition)
    return Dict{String, Any}(
        "leftParameter" => transition.left_parameter,
        "rightParameter" => transition.right_parameter,
        "location" => transition.location,
        "fromMode" => transition.from_mode,
        "toMode" => transition.to_mode,
    )
end

function _mode_assimilation_view_payload(session::WorkbenchSession,
                                         alignment::ModeSequenceAlignment,
                                         acceptance::Union{Nothing, HardwareAcceptanceResult}=nothing)
    summary = _mode_assimilation_summary(alignment)
    predicted = alignment.predicted
    theory = predicted.sequence
    experiment = alignment.experimental
    return Dict{String, Any}(
        "kind" => "modeAlignment",
        "layout" => Dict(
            "title" => "$(session.system_label) — measured mode alignment",
            "xTitle" => String(theory.parameter_name),
            "yTitle" => "Source",
        ),
        "systemName" => predicted.system_name,
        "parameterName" => String(theory.parameter_name),
        "fixedParameterName" => String(predicted.fixed_parameter_name),
        "requestedFixedValue" => predicted.requested_fixed_value,
        "selectedFixedValue" => predicted.selected_fixed_value,
        "statusEvidence" => predicted.status_evidence,
        "theory" => Dict(
            "source" => theory.source,
            "parameterValues" => copy(theory.parameter_values),
            "modes" => copy(theory.modes),
        ),
        "experiment" => Dict(
            "source" => experiment.source,
            "parameterName" => String(experiment.parameter_name),
            "parameterValues" => copy(experiment.parameter_values),
            "alignedParameterValues" => copy(alignment.aligned_parameter_values),
            "modes" => copy(experiment.modes),
            "weights" => copy(experiment.weights),
            "predictedModes" => copy(alignment.predicted_modes),
            "statuses" => String.(alignment.observation_statuses),
        ),
        "summary" => Dict(
            "observationCount" => summary.observation_count,
            "matchedObservations" => summary.matched_observations,
            "mismatchedObservations" => summary.mismatched_observations,
            "unresolvedObservations" => summary.unresolved_observations,
            "outsideObservations" => summary.outside_observations,
            "agreementScore" => summary.agreement_score,
            "coverage" => summary.coverage,
            "overallScore" => summary.overall_score,
            "observedTransitionCount" => summary.observed_transition_count,
            "predictedTransitionCount" => summary.predicted_transition_count,
            "matchedTransitionCount" => summary.matched_transition_count,
            "unexpectedTransitionCount" => summary.unexpected_transition_count,
            "transitionPrecision" => summary.transition_precision,
            "transitionRecall" => summary.transition_recall,
            "transitionF1" => summary.transition_f1,
        ),
        "transitionComparisons" => [
            Dict{String, Any}(
                "observed" => _mode_transition_view(comparison.observed),
                "predicted" => isnothing(comparison.predicted) ? nothing :
                    _mode_transition_view(comparison.predicted),
                "status" => String(comparison.status),
                "distance" => comparison.distance,
            )
            for comparison in alignment.transition_comparisons
        ],
        "unexpectedTransitions" => _mode_transition_view.(alignment.unexpected_transitions),
        "config" => Dict(
            "experimentalScale" => alignment.config.experimental_scale,
            "experimentalOffset" => alignment.config.experimental_offset,
            "transitionTolerance" => alignment.config.transition_tolerance,
        ),
        "acceptance" => isnothing(acceptance) ? nothing :
            _hardware_acceptance_view_payload(acceptance),
    )
end

function _hardware_acceptance_mismatch_payload(mismatch::HardwareAcceptanceMismatch)
    return Dict{String, Any}(
        "observationIndex" => mismatch.observation_index,
        "measuredParameter" => mismatch.measured_parameter,
        "alignedParameter" => mismatch.aligned_parameter,
        "measuredMode" => mismatch.measured_mode,
        "predictedMode" => mismatch.predicted_mode,
        "observationStatus" => String(mismatch.observation_status),
        "requiredShift" => mismatch.required_shift,
        "margin" => mismatch.margin,
        "marginAxis" => isnothing(mismatch.margin_axis) ? nothing : String(mismatch.margin_axis),
        "toleranceProbability" => mismatch.tolerance_probability,
        "marginStatus" => String(mismatch.margin_status),
        "message" => mismatch.message,
    )
end

function _hardware_acceptance_view_payload(result::HardwareAcceptanceResult)
    summary = _hardware_acceptance_summary(result)
    return Dict{String, Any}(
        "verdict" => String(result.verdict),
        "certificateKind" => String(result.certificate_kind),
        "certificateVerdict" => String(result.certificate_verdict),
        "acceptedCertificateVerdicts" => String.(result.accepted_certificate_verdicts),
        "score" => result.score,
        "summary" => Dict(
            "mismatchCount" => summary.mismatch_count,
            "outsideMarginCount" => summary.outside_margin_count,
            "insideMarginCount" => summary.inside_margin_count,
            "unresolvedMarginCount" => summary.unresolved_margin_count,
        ),
        "mismatches" => _hardware_acceptance_mismatch_payload.(result.mismatches),
        "certificateItems" => _plain(result.certificate_items),
        "timestamp" => string(result.timestamp),
    )
end

function _mode_acceptance_certificate(certificate_session_id::AbstractString)
    isempty(certificate_session_id) && return nothing
    cert_session = lock(_WORKBENCH_LOCK) do
        get(_WORKBENCH_SESSIONS, String(certificate_session_id), nothing)
    end
    isnothing(cert_session) && throw(ArgumentError(
        "Hardware acceptance certificate session '$certificate_session_id' is not loaded."))
    if cert_session.analysis_type == "robust_chaos_region"
        result = get(cert_session.data, "robust_chaos_region_result", nothing)
        _is_robust_chaos_region_result(result) || throw(ArgumentError(
            "Certificate session '$certificate_session_id' does not hold a robust-chaos region result."))
        return (session=cert_session, certificate=result)
    elseif cert_session.analysis_type == "robust_chaos"
        certificate = get(cert_session.data, "robust_chaos_certificate", nothing)
        certificate isa RobustChaosCertificate || throw(ArgumentError(
            "Certificate session '$certificate_session_id' does not hold a robust-chaos certificate."))
        return (session=cert_session, certificate=certificate)
    end
    throw(ArgumentError(
        "Hardware acceptance requires a robust-chaos certificate session; got '$(cert_session.analysis_type)'."))
end

function _mode_hardware_acceptance(session::WorkbenchSession,
                                   map_result::BifurcationMapResult,
                                   alignment::ModeSequenceAlignment,
                                   payload::AbstractDict)
    request = _jsonish_dict(get(payload, "hardwareAcceptance", Dict{String, Any}()))
    isempty(request) && return nothing
    enabled = _as_bool(get(request, "enabled", true), true)
    enabled || return nothing
    certificate_session_id = _as_string(get(request, "certificateSessionId", ""), "")
    certificate_ctx = _mode_acceptance_certificate(certificate_session_id)
    isnothing(certificate_ctx) && return nothing
    edge_policy = _mode_acceptance_symbol(
        get(request, "edgePolicy", "ignore"),
        _MODE_ACCEPTANCE_EDGE_POLICIES,
        "edgePolicy",
        "ignore",
    )
    boundary = _regime_boundary_distances(
        map_result;
        config=RegimeBoundaryConfig(edge_policy=edge_policy),
    )
    accepted_raw = get(request, "acceptedCertificateVerdicts", ["certified"])
    accepted = accepted_raw isa AbstractVector ?
        Symbol[
            _mode_acceptance_symbol(
                value,
                _MODE_ACCEPTANCE_CERT_VERDICTS,
                "acceptedCertificateVerdicts entry",
                "certified",
            )
            for value in accepted_raw
        ] :
        [:certified]
    config = _hardware_acceptance_config(
        axis_calibration=:provided,
        min_overall_score=_as_float(get(request, "minOverallScore", 0.0), 0.0),
        min_transition_f1=haskey(request, "minTransitionF1") && !isnothing(get(request, "minTransitionF1", nothing)) ?
            _as_float(get(request, "minTransitionF1", 0.0), 0.0) : nothing,
        accepted_certificate_verdicts=accepted,
        margin_slack=_as_float(get(request, "marginSlack", 0.0), 0.0),
    )
    result = _hardware_acceptance_test(
        alignment,
        certificate_ctx.certificate;
        boundary,
        config,
    )
    return (result=result, certificate_session=certificate_ctx.session)
end

function _mode_assimilation_route_payload(session::WorkbenchSession,
                                          payload::AbstractDict)
    session.analysis_type == "bifurcation_map" || throw(ArgumentError(
        "Measured mode comparison is available only for bifurcation-map sessions; this is a '$(session.analysis_type)' session."))
    map_result = get(session.data, "bifurcation_map", nothing)
    map_result isa BifurcationMapResult || throw(ArgumentError(
        "This session does not hold a bifurcation-map result to compare."))

    csv_content = _as_string(get(payload, "csv", ""), "")
    isempty(strip(csv_content)) && throw(ArgumentError("Choose a CSV file containing measured modes."))
    ncodeunits(csv_content) <= _MODE_SEQUENCE_CSV_MAX_BYTES || throw(ArgumentError(
        "Measured mode CSV exceeds the 1 MB upload limit."))

    varying_default = String(map_result.param_names[1])
    varying_parameter = Symbol(_as_string(
        get(payload, "varyingParameter", varying_default),
        varying_default,
    ))
    fixed_value = _as_float(get(payload, "fixedValue", nothing), NaN)
    isfinite(fixed_value) || throw(ArgumentError(
        "Enter a finite fixed-parameter value for the operating-map cross-section."))
    source = _as_string(get(payload, "source", "Experiment"), "Experiment")
    parameter_column = _as_string(get(payload, "parameterColumn", "parameter"), "parameter")
    mode_column = _as_string(get(payload, "modeColumn", "mode"), "mode")
    weight_column_raw = _as_string(get(payload, "weightColumn", "weight"), "weight")
    weight_column = isempty(strip(weight_column_raw)) ? nothing : weight_column_raw
    experimental_parameter_name = Symbol(_as_string(
        get(payload, "experimentalParameterName", parameter_column),
        parameter_column,
    ))
    aliases_raw = get(payload, "modeAliases", Dict{String, Any}())
    aliases = Dict{String, String}(
        String(key) => _as_string(value, "")
        for (key, value) in _jsonish_dict(aliases_raw)
    )
    config = _mode_assimilation_config(
        experimental_scale=_as_float(get(payload, "experimentalScale", 1.0), 1.0),
        experimental_offset=_as_float(get(payload, "experimentalOffset", 0.0), 0.0),
        transition_tolerance=_as_float(get(payload, "transitionTolerance", 0.0), 0.0),
        mode_aliases=aliases,
    )
    measured = _load_mode_sequence_csv(
        IOBuffer(csv_content);
        parameter_column,
        mode_column,
        weight_column,
        parameter_name=experimental_parameter_name,
        source,
    )
    cross_section = _operating_map_cross_section(
        map_result;
        varying_parameter,
        fixed_value,
        source="Computed map",
    )
    alignment = _assimilate_mode_sequence(measured, cross_section; config)
    acceptance_ctx = _mode_hardware_acceptance(session, map_result, alignment, payload)
    acceptance = isnothing(acceptance_ctx) ? nothing : acceptance_ctx.result
    lock(_WORKBENCH_LOCK) do
        session.data["mode_assimilation"] = alignment
        if isnothing(acceptance)
            pop!(session.data, "hardware_acceptance", nothing)
        else
            session.data["hardware_acceptance"] = acceptance
            certificate_session = acceptance_ctx.certificate_session
            certificate_session.data["mode_assimilation"] = alignment
            certificate_session.data["hardware_acceptance"] = acceptance
        end
    end
    return _mode_assimilation_view_payload(session, alignment, acceptance)
end
