const _MODE_SEQUENCE_CSV_MAX_BYTES = 1_000_000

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
                                         alignment::ModeSequenceAlignment)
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
    )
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
    lock(_WORKBENCH_LOCK) do
        session.data["mode_assimilation"] = alignment
    end
    return _mode_assimilation_view_payload(session, alignment)
end
