# DynamicsKit boundary
#
# The workbench server was originally a file `include`d into the analysis library, so it called the
# library's historical underscore-private helpers directly. As a separate package it depends only on
# the public DynamicsKit API; this file is the single point of coupling — it binds each legacy
# underscore name the server still uses to the public symbol that now provides it. If DynamicsKit
# renames a public symbol, only this file changes.

# Parameter mapping
const _inject_param = inject_param
const _build_params = build_sweep_params
const _basins_ic_template = basins_ic_template

# Analysis kernels
const _resolve_initial_state = resolve_initial_state
const _sample_discrete_orbit = sample_discrete_orbit
const _sample_continuous_poincare_orbit = sample_continuous_poincare_orbit
const _detect_discrete_map_period = detect_discrete_map_period
const _detect_continuous_poincare_period = detect_continuous_poincare_period
# `bifurcation_map_kernel` returns `(result, diagnostics)` and accepts the `cells=` cache hook, both
# of which the public `bifurcation_map` deliberately drops.
const _bifurcation_map = bifurcation_map_kernel
# First-class adaptive operating-map: constructs `AdaptiveMapConfig` from `mapSamplingMode=adaptive`
# run config and calls this function; the coarse grid is re-used via the `cells=` hook when available.
const _adaptive_bifurcation_map = adaptive_bifurcation_map
const _adaptive_map_summary     = adaptive_map_summary
const _serialize_adaptive_map_result   = serialize_adaptive_map_result
const _deserialize_adaptive_map_result = deserialize_adaptive_map_result
const _map_status_label = map_status_label
const _atlas_hidden_period_sample_indices = atlas_hidden_period_sample_indices

# Map-aware fold/flip/NS special-point emission and normal-form payloads.
const _map_special_points = map_special_points
const _serialize_map_normal_form = serialize_map_normal_form

# Border-collision (BCB) interpretation for continuous piecewise-smooth `DiscreteMap` systems with
# switching events. The server only scans a branch for collisions; the library owns the rigorous
# classification and its wire format, so the point serializers below are the single source of truth
# for persistence (never a competing workbench-local format).
const _border_collision_points = border_collision_points
const _serialize_border_collision_point = serialize_border_collision_point
const _deserialize_border_collision_point = deserialize_border_collision_point
const _border_scenario_predict = border_scenario_predict
const _serialize_border_scenario_prediction = serialize_border_scenario_prediction

# Flow-side Filippov grazing/sliding diagnostics for ContinuousODE systems with scalar SwitchingEvent
# guards. The library owns the numerical definitions and wire format.
const _filippov_grazing_config = FilippovGrazingConfig
const _filippov_grazing_locus_config = FilippovGrazingLocusConfig
const _filippov_guard_diagnostic = filippov_guard_diagnostic
const _filippov_grazing_points = filippov_grazing_points
const _filippov_grazing_locus = filippov_grazing_locus
const _serialize_filippov_grazing_result = serialize_filippov_grazing_result
const _deserialize_filippov_grazing_result = deserialize_filippov_grazing_result
const _serialize_filippov_grazing_locus_result = serialize_filippov_grazing_locus_result
const _deserialize_filippov_grazing_locus_result = deserialize_filippov_grazing_locus_result

# Result & diagnostics accessors
const _branch_points = branch_points
const _trim_branch_to_period = trim_branch_to_period
const _collect_distinct_period_branches = collect_distinct_period_branches
const _map_stability = branch_stability
const _branches_for_skeleton_param = branches_for_skeleton_param
const _is_duplicate_branch = is_duplicate_branch
const _poincare_projected = poincare_projected
const _splice_refined_continuous_branches = splice_refined_continuous_branches
const _map_lyapunov_diagnostics = map_lyapunov_diagnostics
const _map_neighbor_seed_diagnostics = map_neighbor_seed_diagnostics
const _poincare_crossing_diagnostics_summary = poincare_crossing_diagnostics_summary
const _orbit_geometry_summary = orbit_geometry_summary
const _branch_family_assignments = branch_family_assignments
const _branch_basin_assignments = branch_basin_assignments

# 2D-map effective settings: the library exposes a single `map_effective_settings` accessor; the
# server's historical per-field helpers are thin projections over it (arities preserved so the
# explicit-grid / explicit-transient call sites stay behaviour-identical).
_map_seed_mode(cfg) = map_effective_settings(cfg).seed_mode
_map_seed_mode(cfg, full_transient) = map_effective_settings(cfg; full_transient=full_transient).seed_mode
_map_lyapunov_enabled(cfg) = map_effective_settings(cfg).lyapunov_enabled
_map_lyapunov_iterations(cfg) = map_effective_settings(cfg).lyapunov_iterations
_map_lyapunov_transient(cfg) = map_effective_settings(cfg).lyapunov_transient
_map_multistability_enabled(cfg) = map_effective_settings(cfg).multistability_enabled
_map_transient_budget(cfg) = map_effective_settings(cfg).transient_budget
_map_effective_neighbor_transient(cfg) = map_effective_settings(cfg).neighbor_transient
_map_effective_neighbor_transient(cfg, full_transient) = map_effective_settings(cfg; full_transient=full_transient).neighbor_transient
_map_effective_tile_sizes(cfg, na, nb, seed_mode=nothing) = map_effective_settings(cfg; na=na, nb=nb).tile_sizes
_map_tile_count(cfg, na, nb, seed_mode=nothing) = map_effective_settings(cfg; na=na, nb=nb).tile_count

# Result serialization — the library owns the JSON-plain wire format for its own result types
# (single source of truth; the server's session persistence builds on these).
const _serialize_bruteforce_result = serialize_bruteforce_result
const _deserialize_bruteforce_result = deserialize_bruteforce_result
const _serialize_branch_result = serialize_branch_result
const _deserialize_branch_result = deserialize_branch_result
const _serialize_atlas_result = serialize_atlas_result
const _deserialize_atlas_result = deserialize_atlas_result
const _serialize_codim2_continuation_result = serialize_codim2_continuation_result
const _deserialize_codim2_continuation_result = deserialize_codim2_continuation_result

# Trace-data helpers (data behind the Plots recipes)
const _branch_plot_traces = branch_plot_traces
const _resolve_plot_params = resolve_plot_params
const _branch_point_state = branch_point_state
const _orbit_phase_alignment_shift = orbit_phase_alignment_shift
const _phase_jump_break_indices = phase_jump_break_indices
const _trace_breaks = trace_breaks
const _codim2_curve_label = codim2_curve_label
const _codim2_valid_runs = codim2_valid_runs

# Robust-chaos certificate
const _robust_chaos_certificate = robust_chaos_certificate
const _robust_chaos_evidence = robust_chaos_evidence
const _serialize_robust_chaos_certificate = serialize_robust_chaos_certificate
const _deserialize_robust_chaos_certificate = deserialize_robust_chaos_certificate
const _serialize_robust_chaos_evidence = serialize_robust_chaos_evidence
const _deserialize_robust_chaos_evidence = deserialize_robust_chaos_evidence
const _robust_chaos_region_certificate = robust_chaos_region_certificate
const _robust_chaos_region_config = RobustChaosRegionConfig
const _serialize_robust_chaos_region_result = serialize_robust_chaos_region_result
const _deserialize_robust_chaos_region_result = deserialize_robust_chaos_region_result
_is_robust_chaos_region_result(result) = result isa RobustChaosRegionResult

# Branch reachability: multistability-aware census that reports, per continuation/atlas
# branch, the seed-basin fraction that reaches it at each parameter knot. The workbench stages this
# only from a completed continuation/atlas source; the library owns the census and its wire format.
const _branch_reachability = branch_reachability
const _reachability_category_counts = reachability_category_counts
const _reachability_category_fractions = reachability_category_fractions
const _branch_reachability_fractions = branch_reachability_fractions
const _branch_reachability_status_label = branch_reachability_status_label
const _serialize_branch_reachability_result = serialize_branch_reachability_result
const _deserialize_branch_reachability_result = deserialize_branch_reachability_result

# Tolerance and regime-margin fields both derive from a completed 2D bifurcation-map result.
# `regime_boundary_distances` is the cheap deterministic margin transform (lazy, same-session view);
# `tolerance_regime_map` is the Monte-Carlo component-tolerance propagation (derived heatmap session).
# The workbench supplies neither `cells` nor `status_codes` because the map runner does not retain a
# MapCellGrid in session data — classification runs on periodicity alone (status_evidence=false).
const _regime_boundary_distances = regime_boundary_distances
const _tolerance_regime_map = tolerance_regime_map
const _regime_boundary_summary = regime_boundary_summary
const _tolerance_regime_summary = tolerance_regime_summary
const _serialize_regime_boundary_result = serialize_regime_boundary_result
const _deserialize_regime_boundary_result = deserialize_regime_boundary_result
const _serialize_tolerance_map_result = serialize_tolerance_map_result
const _deserialize_tolerance_map_result = deserialize_tolerance_map_result

# Experimental mode-sequence assimilation is derived from a retained bifurcation map and an uploaded
# CSV route. The library owns input validation, matching semantics, scores, and persistence.
const _mode_assimilation_config = ModeAssimilationConfig
const _load_mode_sequence_csv = load_mode_sequence_csv
const _operating_map_cross_section = operating_map_cross_section
const _assimilate_mode_sequence = assimilate_mode_sequence
const _mode_assimilation_summary = mode_assimilation_summary
const _serialize_mode_sequence_alignment = serialize_mode_sequence_alignment
const _deserialize_mode_sequence_alignment = deserialize_mode_sequence_alignment
const _hardware_acceptance_config = HardwareAcceptanceConfig
const _hardware_acceptance_test = hardware_acceptance_test
const _hardware_acceptance_summary = hardware_acceptance_summary
const _serialize_hardware_acceptance_result = serialize_hardware_acceptance_result
const _deserialize_hardware_acceptance_result = deserialize_hardware_acceptance_result

# Codim-2 organising points: test-function pass over Codim2ContinuationResult loci from
# engine=:defining_system to locate cusp, generalized-flip, fold-flip, 1:1/1:2 resonance, and
# Bautin points.  The workbench owns the session-storage layer; the library owns the detector and
# the wire format for individual Codim2SpecialPoint structs.
const _codim2_special_points = codim2_special_points
const _serialize_codim2_special_point = serialize_codim2_special_point
const _deserialize_codim2_special_point = deserialize_codim2_special_point

const _connecting_orbit_config = ConnectingOrbitConfig
const _cycle_connection_seed_config = CycleConnectionSeedConfig
const _homoclinic_orbit_continuation = homoclinic_orbit_continuation
const _cycle_connection_continuation = cycle_connection_continuation
const _serialize_homoclinic_branch_result = serialize_homoclinic_branch_result

# Chaos-source inverse design: coarse-to-fine parameter-space search that finds design
# parameter values satisfying a target operating-band robust-chaos specification with
# prescribed signal amplitude and spectral properties.
const _chaos_design_variable = ChaosDesignVariable
const _chaos_design_target = ChaosDesignTarget
const _chaos_design_signal_config = ChaosDesignSignalConfig
const _chaos_design_config = ChaosDesignConfig
const _design_chaos_source = design_chaos_source
const _chaos_design_summary = chaos_design_summary
const _serialize_chaos_design_result = serialize_chaos_design_result
const _deserialize_chaos_design_result = deserialize_chaos_design_result
