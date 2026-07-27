# Small presentation/validation helpers the server owns its own copy of (they are trivial and
# UI-facing; the analysis library keeps its private equivalents for its own use).

# Default state-variable names for an n-dimensional system (x1, x2, …).
_default_state_names(dim::Int) = [Symbol(:x, i) for i in 1:dim]

function _workbench_atlas_recon_calibration_mode(value)
    raw = lowercase(strip(string(value)))
    raw in ("fixed", "auto") ||
        error("Expected atlasReconCalibration to be fixed or auto; got $(repr(value)).")
    return Symbol(raw)
end

_lyapunov_field_method(result::LyapunovFieldResult) = result.lyapunov_method

_lyapunov_field_normalization(result::LyapunovFieldResult) = result.normalization

function _workbench_lyapunov_field_result(a_grid,
                                          b_grid,
                                          exponents,
                                          classification_status_codes,
                                          estimation_status_codes,
                                          sample_counts,
                                          neutral_tolerance,
                                          system_name,
                                          param_names,
                                          timestamp;
                                          compute_backend::Symbol=:cpu,
                                          lyapunov_method::Symbol=:two_trajectory,
                                          normalization::Symbol=:unspecified)
    return LyapunovFieldResult(
        a_grid, b_grid, exponents, classification_status_codes, estimation_status_codes,
        sample_counts, neutral_tolerance, system_name, param_names, timestamp;
        compute_backend=compute_backend,
        lyapunov_method=lyapunov_method,
        normalization=normalization,
    )
end

# Reject `lyapunov_field` configs that the exact fixed-seed field cannot honour.
function _validate_direct_lyapunov_field_config(config::BifurcationMapConfig)
    config.a_index != config.b_index || throw(ArgumentError(
        "lyapunov_field requires two distinct parameter axes; got a_index=$(config.a_index) and b_index=$(config.b_index)."
    ))
    !config.reuse_neighbor_seeds || throw(ArgumentError(
        "lyapunov_field computes an exact fixed-seed field and does not support neighbour-seeded traversal. " *
        "Pass BifurcationMapConfig(reuse_neighbor_seeds=false, ...)."
    ))
    isempty(config.multistability_initial_points) || throw(ArgumentError(
        "lyapunov_field does not support multistability_initial_points; use one fixed initial condition per run."
    ))
    return nothing
end

# Render a continuation error (string or exception) into a message string.
_continuation_error_message(err) = err isa AbstractString ? String(err) : sprint(showerror, err)

# Timestamp <-> ISO-string helpers for the server's own session/snapshot serializers (generic date
# formatting, not coupled to any library type — the workbench keeps its own trivial copy).
_serialize_timestamp(dt::DateTime) = Dates.format(dt, dateformat"yyyy-mm-ddTHH:MM:SS.s")
_deserialize_timestamp(value) = DateTime(String(value))
