# Small presentation/validation helpers the server owns its own copy of (they are trivial and
# UI-facing; the analysis library keeps its private equivalents for its own use).

# Default state-variable names for an n-dimensional system (x1, x2, …).
_default_state_names(dim::Int) = [Symbol(:x, i) for i in 1:dim]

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
    !config.adaptive_refinement_enabled || throw(ArgumentError(
        "lyapunov_field does not support adaptive_refinement_enabled; rerun at higher resolution instead."
    ))
    return nothing
end

# Render a continuation error (string or exception) into a message string.
_continuation_error_message(err) = err isa AbstractString ? String(err) : sprint(showerror, err)

# Timestamp <-> ISO-string helpers for the server's own session/snapshot serializers (generic date
# formatting, not coupled to any library type — the workbench keeps its own trivial copy).
_serialize_timestamp(dt::DateTime) = Dates.format(dt, dateformat"yyyy-mm-ddTHH:MM:SS.s")
_deserialize_timestamp(value) = DateTime(String(value))
