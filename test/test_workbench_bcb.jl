using JSON3

# Border-collision bifurcation (BCB) interpretation is automatic, branch-attached special-point
# data for continuous piecewise-smooth `DiscreteMap` systems that declare switching events. These
# tests drive the shipped demo fixture (`examples/border_collision_demo`) through the real runner so
# they also guard the importable browser demo.

const _BCB_DEMO_MANIFEST = normpath(joinpath(@__DIR__, "..", "examples", "border_collision_demo", "model.json"))

# Register the runtime-loaded demo model as a top-level statement, before the testset closure is
# entered, so the running task's world age already includes the imported model function. Registering
# it inside the closure would leave the model "too new" to call (a world-age error), because the
# task's world is fixed when the closure is entered.
const _BCB_REGISTRATION = DynamicsKitWorkbench._register_imported_systems(
    Dict{String, Any}("filePath" => _BCB_DEMO_MANIFEST))
const _BCB_SPEC = only(_BCB_REGISTRATION["systems"])

function _bcb_continuation_payload(spec; extra=Dict{String, Any}())
    run_config = merge(
        Dict{String, Any}(pairs(spec["analysisDefaults"])),
        Dict{String, Any}("threaded" => false, "fileCache" => false, "cacheSalt" => string(time_ns())),
        extra,
    )
    return Dict{String, Any}(
        "analysisType" => "continuation",
        "systemKey" => spec["id"],
        "systemOptions" => Dict{String, Any}(),
        "runConfig" => run_config,
    )
end

_bcb_points(specials) = [p for p in specials if String(get(p, "type", "")) == "bcb"]

with_temp_workbench_dirs() do _paths
@testset "Border-collision bifurcation interpretation" begin
    @test _BCB_REGISTRATION["importedCount"] == 1
    @test isempty(_BCB_REGISTRATION["errors"])
    @test DynamicsKitWorkbench._deserialize_border_collision_points(nothing) ==
          Dict{String, Any}()

    @testset "Continuation attaches a persistence BCB near the border crossing" begin
        session = DynamicsKitWorkbench._run_workbench_analysis(_bcb_continuation_payload(_BCB_SPEC))
        @test session.analysis_type == "continuation"

        bcb_sets = session.data["border_collision_points"]
        @test bcb_sets isa AbstractDict
        @test Set(keys(bcb_sets)) == Set(entry.id for entry in session.current_snapshot.branches)
        @test any(!isempty, values(bcb_sets))

        specials = DynamicsKitWorkbench._session_payload(session)["plot"]["currentSnapshot"]["specialPoints"]
        bcb = _bcb_points(specials)
        @test length(bcb) == 1
        point = only(bcb)
        @test point["source"] == "bcb"
        @test point["scenario"] == "persistence"
        @test point["status"] == "ok"
        @test point["event"] == "border"
        @test point["period"] == 1
        @test point["converged"] == true
        @test abs(Float64(point["param"])) < 1e-4
        @test abs(Float64(point["x1"])) < 1e-4
        @test point["branchId"] in Set(entry.id for entry in session.current_snapshot.branches)

        classification = point["classification"]
        @test classification["scenario"] == "persistence"
        @test classification["status"] == "ok"
        @test classification["generic"] == true
        @test classification["transversal"] == true
        @test classification["companionExists"] == false
        @test classification["warnings"] isa AbstractVector
        # The local classifier must never imply chaos / robust chaos / period adding / torus.
        inference = lowercase(String(classification["inference"]))
        @test occursin("persist", inference)

        # Save/load round-trips the library-owned wire format (single source of truth).
        restored = DynamicsKitWorkbench._deserialize_workbench_session(
            DynamicsKitWorkbench._serialize_workbench_session(session))
        restored_sets = restored.data["border_collision_points"]
        @test restored_sets isa AbstractDict
        stored_point = only(only(v for v in values(restored_sets) if !isempty(v)))
        @test stored_point["format"] == "border-collision-point-v1"
        @test stored_point["classification"]["format"] == "border-collision-classification-v1"
        restored_bcb = _bcb_points(
            DynamicsKitWorkbench._session_payload(restored)["plot"]["currentSnapshot"]["specialPoints"])
        @test length(restored_bcb) == 1
        @test only(restored_bcb)["scenario"] == "persistence"
        @test only(restored_bcb)["status"] == "ok"

        # Positional (legacy) persistence: reshape the keyed set into a branch-ordered vector.
        positional = DynamicsKitWorkbench._serialize_workbench_session(session)
        positional_data = Dict{String, Any}(pairs(positional["data"]))
        keyed_sets = positional_data["border_collision_points"]
        positional_data["border_collision_points"] = [
            keyed_sets[entry.id] for entry in session.current_snapshot.branches
        ]
        positional["data"] = positional_data
        restored_positional = DynamicsKitWorkbench._deserialize_workbench_session(positional)
        @test restored_positional.data["border_collision_points"] isa AbstractVector
        positional_bcb = _bcb_points(
            DynamicsKitWorkbench._session_payload(restored_positional)["plot"]["currentSnapshot"]["specialPoints"])
        @test length(positional_bcb) == 1
        @test only(positional_bcb)["scenario"] == "persistence"

        # A non-ok point whose locating parameter is unavailable remains visible at an explicit
        # branch anchor without pretending that the anchor is the collision location.
        stored_set = only(v for v in values(bcb_sets) if !isempty(v))
        stored_point = only(stored_set)
        original_param = stored_point["param"]
        stored_point["param"] = NaN
        anchored = only(_bcb_points(
            DynamicsKitWorkbench._session_payload(session)["plot"]["currentSnapshot"]["specialPoints"]))
        @test isfinite(Float64(anchored["param"]))
        @test anchored["parameterLocated"] == false
        stored_point["param"] = original_param
    end

    @testset "No BCB output for ODE or switching-free map systems" begin
        session = DynamicsKitWorkbench._run_workbench_analysis(_bcb_continuation_payload(_BCB_SPEC))
        cont_config = session.data["cont_config"]
        base_params = session.base_params
        no_entries = DynamicsKitWorkbench.WorkbenchBranchEntry[]

        # ODEs never carry border collisions.
        @test isempty(DynamicsKitWorkbench._continuation_border_collision_points(
            radial_oscillator(), no_entries, [1.0], cont_config))

        # A `DiscreteMap` with no switching events is smooth — no guard, no BCB.
        smooth_map = DiscreteMap((x, p) -> SVector(0.5 * x[1] + p[1]), 1, [:mu], "smooth map")
        @test isempty(DynamicsKitWorkbench._continuation_border_collision_points(
            smooth_map, session.current_snapshot.branches, base_params, cont_config))

        # A switching-free builtin map (Hénon) yields no BCB data on a full run.
        henon_session = DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
            "analysisType" => "continuation",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.2, "b" => 0.3),
                "bifurcationParam" => "a", "paramMin" => 0.0, "paramMax" => 0.35,
                "periods" => [1], "skeletonParams" => [0.2], "skeletonParam" => 0.2,
                "maxBranchesPerPeriod" => 1, "searchMin" => [-2.0, -1.0], "searchMax" => [2.0, 1.0],
                "ds" => 0.01, "dsmax" => 0.03, "maxSteps" => 200,
                "threaded" => false, "fileCache" => false, "cacheSalt" => string(time_ns()),
            ),
        ))
        @test !haskey(henon_session.data, "border_collision_points") ||
              isempty(henon_session.data["border_collision_points"])
        henon_specials = DynamicsKitWorkbench._session_payload(henon_session)["plot"]["currentSnapshot"]["specialPoints"]
        @test isempty(_bcb_points(henon_specials))
    end

    @testset "Branch-identity keys: pending recompute, existing preserved" begin
        session = DynamicsKitWorkbench._run_workbench_analysis(_bcb_continuation_payload(_BCB_SPEC))
        cont_config = session.data["cont_config"]
        entries = session.current_snapshot.branches

        # Recompute from scratch: every branch id is filled in.
        delete!(session.data, "border_collision_points")
        recomputed = DynamicsKitWorkbench._ensure_border_collision_points!(session, entries, cont_config)
        @test Set(keys(recomputed)) == Set(entry.id for entry in entries)
        @test any(!isempty, values(recomputed))

        # Existing identities are not recomputed: a sentinel already keyed by entry.id survives.
        sentinel = Dict{String, Any}[Dict{String, Any}("format" => "sentinel")]
        session.data["border_collision_points"] = Dict{String, Any}(entries[1].id => sentinel)
        preserved = DynamicsKitWorkbench._ensure_border_collision_points!(session, entries, cont_config)
        @test preserved[entries[1].id] === sentinel
    end

    @testset "Atlas preview refinement enriches new branch identities" begin
        atlas_run_config = merge(
            Dict{String, Any}(pairs(_BCB_SPEC["analysisDefaults"])),
            Dict{String, Any}(
                "bfSteps" => 24, "bfIterations" => 120, "bfTransient" => 80,
                "atlasReconSteps" => 16, "atlasMaxRefinementDepth" => 1,
                "threaded" => false, "fileCache" => false, "cacheSalt" => string(time_ns()),
            ),
        )
        atlas_session = DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
            "analysisType" => "atlas",
            "systemKey" => _BCB_SPEC["id"],
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => atlas_run_config,
        ))
        @test atlas_session.analysis_type == "atlas"
        @test !isempty(atlas_session.current_snapshot.branches)
        @test Set(keys(atlas_session.data["border_collision_points"])) ==
              Set(entry.id for entry in atlas_session.current_snapshot.branches)

        branch_points = atlas_session.current_snapshot.branches[1].branch.branch.branch
        pmin = minimum(pt.param for pt in branch_points)
        pmax = maximum(pt.param for pt in branch_points)
        preview = DynamicsKitWorkbench._create_preview_snapshot(atlas_session, Dict(
            "selection" => Dict(
                "xMin" => pmin,
                "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3)),
            ),
            "periods" => [1],
            "autoFactor" => true,
        ))
        @test preview isa DynamicsKitWorkbench.WorkbenchSnapshot
        @test all(haskey(atlas_session.data["border_collision_points"], entry.id) for entry in preview.branches)
    end
end
end

lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
    delete!(DynamicsKitWorkbench._WORKBENCH_IMPORTED_SPECS, _BCB_SPEC["id"])
end
