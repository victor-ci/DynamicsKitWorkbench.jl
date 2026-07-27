# Small presentation/validation helpers the server owns its own copy of (they are trivial and
# UI-facing; the analysis library keeps its private equivalents for its own use).

# Default state-variable names for an n-dimensional system (x1, x2, …).
_default_state_names(dim::Int) = [Symbol(:x, i) for i in 1:dim]

_supports_lyapunov_method_config() = :lyapunov_method in fieldnames(BifurcationMapConfig)
_supports_lyapunov_field_provenance() =
    :lyapunov_method in fieldnames(LyapunovFieldResult) &&
    :normalization in fieldnames(LyapunovFieldResult)

function _workbench_bifurcation_map_config(; kwargs...)
    config_kwargs = Dict{Symbol, Any}(kwargs)
    if !_supports_lyapunov_method_config()
        method = get(config_kwargs, :lyapunov_method, :auto)
        method in (:auto, :two_trajectory) || error(
            "The selected Lyapunov field estimator requires a newer DynamicsKit release. " *
            "Use the automatic/two-trajectory estimator with the current pinned library, or run the workbench with a newer DynamicsKit checkout.")
        delete!(config_kwargs, :lyapunov_method)
    end
    return BifurcationMapConfig(; config_kwargs...)
end

_lyapunov_field_method(result::LyapunovFieldResult) =
    _supports_lyapunov_field_provenance() ? getproperty(result, :lyapunov_method) : :two_trajectory

_lyapunov_field_normalization(result::LyapunovFieldResult) =
    _supports_lyapunov_field_provenance() ? getproperty(result, :normalization) : :unspecified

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
    if _supports_lyapunov_field_provenance()
        return LyapunovFieldResult(
            a_grid, b_grid, exponents, classification_status_codes, estimation_status_codes,
            sample_counts, neutral_tolerance, system_name, param_names, timestamp;
            compute_backend=compute_backend,
            lyapunov_method=lyapunov_method,
            normalization=normalization,
        )
    end
    return LyapunovFieldResult(
        a_grid, b_grid, exponents, classification_status_codes, estimation_status_codes,
        sample_counts, neutral_tolerance, system_name, param_names, timestamp;
        compute_backend=compute_backend,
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
