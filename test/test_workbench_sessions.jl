with_temp_workbench_dirs() do _paths
@testset "Workbench session persistence" begin
    @testset "Atlas sessions persist through JLD2 session/result files" begin
        atlas_payload = henon_atlas_payload()

        atlas_session = DynamicsKitWorkbench._run_workbench_analysis(atlas_payload)
        branch_points = atlas_session.current_snapshot.branches[1].branch.branch.branch
        pmin = minimum(pt.param for pt in branch_points)
        pmax = maximum(pt.param for pt in branch_points)
        atlas_session.preview_snapshot = DynamicsKitWorkbench._create_preview_snapshot(atlas_session, Dict(
            "selection" => Dict(
                "xMin" => pmin,
                "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3))
            ),
            "periods" => [1],
            "autoFactor" => true
        ))
        atlas_session.ui_state = Dict{String, Any}(
            "plotControls" => Dict{String, Any}(
                "showAtlasWindows" => true,
                "showAtlasGaps" => true,
                "showAtlasSeedPoints" => true
            )
        )

        session_path = joinpath(_paths.root, "atlas-session.jld2")
        result_path = joinpath(_paths.root, "atlas-result.jld2")

        DynamicsKitWorkbench._save_workbench_session(atlas_session, session_path)
        @test atlas_session.saved_file == session_path
        @test isfile(session_path)

        loaded_session = DynamicsKitWorkbench._load_workbench_session(session_path)
        @test loaded_session.analysis_type == "atlas"
        @test loaded_session.saved_file == session_path
        @test !isnothing(loaded_session.preview_snapshot)
        @test loaded_session.preview_snapshot.label == atlas_session.preview_snapshot.label
        @test loaded_session.ui_state["plotControls"]["showAtlasWindows"] == true
        loaded_payload = DynamicsKitWorkbench._session_payload(loaded_session)
        @test loaded_payload["plot"]["kind"] == "overlay"
        @test haskey(loaded_payload["plot"], "atlas")
        @test !isnothing(loaded_payload["previewSnapshot"])
        @test loaded_payload["atlasCoverageSummary"] == atlas_session.data["coverage_summary"]

        DynamicsKitWorkbench._write_workbench_result(atlas_session, result_path)
        @test isfile(result_path)

        loaded_result = DynamicsKitWorkbench._load_workbench_result(result_path)
        @test loaded_result.analysis_type == "atlas"
        @test isnothing(loaded_result.saved_file)
        @test isnothing(loaded_result.preview_snapshot)
        @test loaded_result.result_file == result_path
        @test loaded_result.cache_hit == true
        result_payload = DynamicsKitWorkbench._session_payload(loaded_result)
        @test result_payload["plot"]["kind"] == "overlay"
        @test haskey(result_payload["plot"], "atlas")
        @test isnothing(result_payload["previewSnapshot"])
        @test result_payload["atlasWindowCount"] == length(loaded_result.data["atlas_result"].windows)
        @test all(!haskey(branch, "familyId") for branch in result_payload["currentSnapshot"]["branches"])

        # Clearing before any metadata has been resolved is a no-op, not a
        # server error. The route calls the same helper.
        @test isnothing(DynamicsKitWorkbench._clear_branch_metadata!(loaded_result))
        fresh_clear_payload = DynamicsKitWorkbench._session_payload(loaded_result)
        @test all(!haskey(branch, "familyId") for branch in fresh_clear_payload["currentSnapshot"]["branches"])

        lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            DynamicsKitWorkbench._WORKBENCH_SESSIONS[loaded_result.id] = loaded_result
        end
        parse_body(resp) = DynamicsKitWorkbench._plain(JSON3.read(String(resp.body)))

        clear_req = DynamicsKitWorkbench.HTTP.Request(
            "POST",
            "/api/runs/$(loaded_result.id)/clear-branch-metadata",
            ["Content-Type" => "application/json"],
            "{}"
        )
        clear_resp = DynamicsKitWorkbench._api_handler(clear_req)
        @test clear_resp.status == 200
        clear_body = parse_body(clear_resp)
        @test all(!haskey(branch, "familyId") for branch in clear_body["session"]["currentSnapshot"]["branches"])

        resolve_req = DynamicsKitWorkbench.HTTP.Request(
            "POST",
            "/api/runs/$(loaded_result.id)/resolve-branch-metadata",
            ["Content-Type" => "application/json"],
            "{}"
        )
        resolve_resp = DynamicsKitWorkbench._api_handler(resolve_req)
        @test resolve_resp.status == 200
        resolved_payload = parse_body(resolve_resp)["session"]
        @test any(haskey(branch, "familyId") for branch in resolved_payload["currentSnapshot"]["branches"])
        @test haskey(loaded_result.ui_state, DynamicsKitWorkbench._BRANCH_METADATA_UI_KEY)

        cleared_resp = DynamicsKitWorkbench._api_handler(clear_req)
        @test cleared_resp.status == 200
        cleared_payload = parse_body(cleared_resp)["session"]
        @test all(!haskey(branch, "familyId") for branch in cleared_payload["currentSnapshot"]["branches"])

        saved_current_snapshot = loaded_result.current_snapshot
        loaded_result.current_snapshot = nothing
        no_snapshot_clear = DynamicsKitWorkbench._api_handler(clear_req)
        @test no_snapshot_clear.status == 200
        @test isnothing(parse_body(no_snapshot_clear)["session"]["currentSnapshot"])
        no_snapshot_resolve = DynamicsKitWorkbench._api_handler(resolve_req)
        @test no_snapshot_resolve.status == 200
        @test isnothing(parse_body(no_snapshot_resolve)["session"]["currentSnapshot"])
        loaded_result.current_snapshot = saved_current_snapshot

        # Regression: result-cache files blank `log_file` on write. After load
        # the session MUST still have a writable log file — otherwise
        # subsequent refinements / previews / route-level errors all happen
        # silently because the preview-route logger short-circuits when
        # log_file is nothing. We expect `_ensure_session_log_file!` to have
        # assigned a fresh path and written the provenance line.
        @test !isnothing(loaded_result.log_file)
        @test isfile(loaded_result.log_file)
        log_contents = read(loaded_result.log_file, String)
        @test occursin("Loaded result cache from", log_contents)
        @test occursin(result_path, log_contents)

        # Same invariant for `_load_workbench_session`. User-saved sessions
        # carry their original log_file forward; we still call
        # `_ensure_session_log_file!` so the load provenance is recorded and
        # subsequent activity is appended to the same log.
        @test !isnothing(loaded_session.log_file)
        @test isfile(loaded_session.log_file)
        session_log = read(loaded_session.log_file, String)
        @test occursin("Loaded session from", session_log)
    end

    @testset "Applying preview persists a refined result artifact" begin
        mktempdir(_paths.root) do case_dir
            atlas_session = DynamicsKitWorkbench._run_workbench_analysis(henon_atlas_payload())
            original_result_path = joinpath(case_dir, "initial-result.notjld2")
            DynamicsKitWorkbench._write_workbench_result(atlas_session, original_result_path)
            atlas_session.result_file = original_result_path

            branch_points = DynamicsKitWorkbench._branch_points(atlas_session.current_snapshot.branches[1].branch)
            pmin = minimum(pt.param for pt in branch_points)
            pmax = maximum(pt.param for pt in branch_points)
            atlas_session.preview_snapshot = DynamicsKitWorkbench._create_preview_snapshot(atlas_session, Dict(
                "selection" => Dict("xMin" => pmin, "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3))),
                "periods" => [1],
                "autoFactor" => true
            ))
            preview_id = atlas_session.preview_snapshot.id

            DynamicsKitWorkbench._apply_preview_snapshot!(atlas_session)
            persisted_path = DynamicsKitWorkbench._persist_applied_preview_result!(atlas_session)

            @test !isnothing(persisted_path)
            @test persisted_path != original_result_path
            @test occursin(".refined.$(atlas_session.id)", persisted_path)
            @test endswith(persisted_path, ".jld2")
            @test atlas_session.result_file == persisted_path
            @test atlas_session.cache_hit == false
            @test isfile(persisted_path)

            loaded_result = DynamicsKitWorkbench._load_workbench_result(persisted_path)
            @test loaded_result.current_snapshot.id == preview_id
            @test isnothing(loaded_result.preview_snapshot)
            @test length(loaded_result.history) == 1

            initial_result = DynamicsKitWorkbench._load_workbench_result(original_result_path)
            @test initial_result.current_snapshot.id != preview_id
        end
    end

    @testset "History snapshots round-trip through JLD2 sidecar files" begin
        atlas_payload = henon_atlas_payload()

        session = DynamicsKitWorkbench._run_workbench_analysis(atlas_payload)
        original_current_id = session.current_snapshot.id
        original_current_branch_count = length(session.current_snapshot.branches)
        branch_points = session.current_snapshot.branches[1].branch.branch.branch
        pmin = minimum(pt.param for pt in branch_points)
        pmax = maximum(pt.param for pt in branch_points)
        session.preview_snapshot = DynamicsKitWorkbench._create_preview_snapshot(session, Dict(
            "selection" => Dict("xMin" => pmin, "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3))),
            "periods" => [1],
            "autoFactor" => true
        ))
        DynamicsKitWorkbench._apply_preview_snapshot!(session)
        @test length(session.history) == 1
        history_snapshot_id = first(session.history).id
        history_branch_count = length(first(session.history).branches)

        session_path = joinpath(_paths.root, "history-sidecars.jld2")
        DynamicsKitWorkbench._save_workbench_session(session, session_path)
        sidecar_path = DynamicsKitWorkbench._history_sidecar_path(session_path, history_snapshot_id)
        @test isfile(sidecar_path)
        stored = JLD2.load(session_path, "session")
        @test stored["format"] == DynamicsKitWorkbench._WORKBENCH_SESSION_FORMAT
        @test stored["history_storage"] == "sidecar"
        invalid_format = deepcopy(stored)
        invalid_format["format"] = "workbench-session-old"
        @test_throws ErrorException DynamicsKitWorkbench._deserialize_workbench_session(
            invalid_format)

        loaded = DynamicsKitWorkbench._load_workbench_session(session_path)
        @test length(loaded.history) == 1
        lazy_snapshot = first(loaded.history)
        @test lazy_snapshot.id == history_snapshot_id
        @test isempty(lazy_snapshot.branches)
        @test !isnothing(DynamicsKitWorkbench._lazy_history_metadata(lazy_snapshot))
        loaded_applied_id = loaded.current_snapshot.id

        payload = DynamicsKitWorkbench._session_payload(loaded)
        @test payload["historyLength"] == 1
        @test payload["history"][1]["branchCount"] == history_branch_count
        @test payload["history"][1]["id"] == history_snapshot_id

        DynamicsKitWorkbench._restore_snapshot!(loaded, history_snapshot_id)
        @test loaded.current_snapshot.id == history_snapshot_id
        @test loaded.current_snapshot.id == original_current_id
        @test length(loaded.current_snapshot.branches) == history_branch_count
        @test length(loaded.current_snapshot.branches) == original_current_branch_count
        @test isnothing(DynamicsKitWorkbench._lazy_history_metadata(loaded.current_snapshot))
        @test length(loaded.history) == 1
        @test first(loaded.history).id == loaded_applied_id
    end

    @testset "Brute-force point-matrix deserialization edge cases" begin
        deser = DynamicsKit._deserialize_point_matrix

        # Matrix payloads (the session serializer's format) preserve dimension,
        # including EMPTY clouds for 1-D / 2-D / 3-D state projections (where a
        # plain reduce(hcat, []) would throw).
        for dim in (1, 2, 3)
            empty_m = deser(Matrix{Float64}(undef, 0, dim))
            @test size(empty_m) == (0, dim)
            @test empty_m isa Matrix{Float64}
        end

        # Non-empty matrix is returned as-is (Float64-coerced), orientation kept.
        nonempty = deser([1 2; 3 4; 5 6])  # Int matrix → Float64
        @test nonempty == [1.0 2.0; 3.0 4.0; 5.0 6.0]
        @test nonempty isa Matrix{Float64}

        # Vector-of-rows (JSON-style) reconstructs an (n × dim) matrix.
        rows = deser([[1.0, 2.0], [3.0, 4.0]])
        @test size(rows) == (2, 2)
        @test rows == [1.0 2.0; 3.0 4.0]

        # Mixed-type rows coerce element-wise to Float64.
        coerced = deser(Any[Any[1, 2.5], Any[3, 4]])
        @test coerced == [1.0 2.5; 3.0 4.0]
        @test coerced isa Matrix{Float64}

        # An empty vector-of-rows has genuinely unknown dimension → 0×0 (no
        # fabricated 2-D shape) and must not throw.
        empty_vec = deser(Vector{Vector{Float64}}())
        @test size(empty_vec) == (0, 0)
        @test empty_vec isa Matrix{Float64}

        # Deserializing an empty-cloud payload (the transient >= iterations
        # scenario that session-load actually passes) reconstructs without error
        # and preserves the stored 2-D shape.
        empty_payload = Dict{String, Any}(
            "params" => Float64[],
            "points" => Matrix{Float64}(undef, 0, 2),
            "paramName" => "a",
        )
        rebuilt = DynamicsKitWorkbench._deserialize_bruteforce_result(empty_payload)
        @test size(rebuilt.points) == (0, 2)
        @test isempty(rebuilt.params)
        @test rebuilt.param_name == :a
    end

    @testset "Named saves, listing sidecars, and guarded deletes" begin
        # Reuses the temp-dir sandbox: the payload matches the first testset's
        # run, so this resolves from the result cache instead of recomputing.
        session = DynamicsKitWorkbench._run_workbench_analysis(henon_atlas_payload())

        @test_throws Exception DynamicsKitWorkbench._workbench_session_path_for_name("../evil")
        @test_throws Exception DynamicsKitWorkbench._workbench_session_path_for_name("")

        named_path = DynamicsKitWorkbench._workbench_session_path_for_name("cascade sweep_v1")
        @test dirname(named_path) == DynamicsKitWorkbench._workbench_session_dir()

        DynamicsKitWorkbench._save_workbench_session(session, named_path)
        DynamicsKitWorkbench._write_workbench_session_sidecar(session, named_path)
        @test isfile(named_path)
        @test isfile(DynamicsKitWorkbench._workbench_session_sidecar_path(named_path))

        items = DynamicsKitWorkbench._list_workbench_sessions()
        @test length(items) == 1
        entry = items[1]
        @test entry["name"] == "cascade sweep_v1"
        @test entry["filePath"] == named_path
        @test entry["systemKey"] == session.system_key
        @test entry["analysisType"] == "atlas"
        @test entry["historyLength"] == length(session.history)
        @test entry["sizeBytes"] > 0

        loaded = DynamicsKitWorkbench._load_workbench_session(entry["filePath"])
        @test loaded.analysis_type == "atlas"
        @test loaded.system_key == session.system_key

        # Sidecars are only written inside the session directory.
        outside_path = joinpath(_paths.root, "outside-session.jld2")
        DynamicsKitWorkbench._save_workbench_session(session, outside_path)
        DynamicsKitWorkbench._write_workbench_session_sidecar(session, outside_path)
        @test !isfile(DynamicsKitWorkbench._workbench_session_sidecar_path(outside_path))

        # Deletes are confined to the session directory.
        @test_throws Exception DynamicsKitWorkbench._delete_workbench_session(outside_path)
        @test isfile(outside_path)
        DynamicsKitWorkbench._delete_workbench_session(named_path)
        @test !isfile(named_path)
        @test !isfile(DynamicsKitWorkbench._workbench_session_sidecar_path(named_path))
        @test isempty(DynamicsKitWorkbench._list_workbench_sessions())
    end

    @testset "Sessions with history can be moved, listed and deleted" begin
        session = DynamicsKitWorkbench._run_workbench_analysis(henon_atlas_payload())
        older = deepcopy(session.current_snapshot)
        older.id = "0f8fad5b-d9cb-469f-a165-70867728950e"
        push!(session.history, older)
        session.log_file = "/home/other-user/logs/run.log"
        session.result_file = "/home/other-user/results/run.jld2"
        elsewhere = mkpath(joinpath(_paths.root, "other-computer"))
        DynamicsKitWorkbench._save_workbench_session(session, joinpath(elsewhere, "moved.jld2"))

        sessions = mkpath(DynamicsKitWorkbench._workbench_session_dir())
        for file in readdir(elsewhere)
            mv(joinpath(elsewhere, file), joinpath(sessions, file))
        end
        DynamicsKitWorkbench._save_workbench_session(session, joinpath(sessions, "moved too.jld2"))
        @test sort([item["name"] for item in DynamicsKitWorkbench._list_workbench_sessions()]) == ["moved", "moved too"]

        loaded = DynamicsKitWorkbench._load_workbench_session(joinpath(sessions, "moved.jld2"))
        @test dirname(loaded.log_file) == DynamicsKitWorkbench._workbench_log_dir()
        @test isfile(loaded.log_file)
        @test loaded.result_file == joinpath(sessions, "moved.jld2")

        DynamicsKitWorkbench._WORKBENCH_SESSIONS[loaded.id] = loaded
        try
            DynamicsKitWorkbench._delete_workbench_session(joinpath(sessions, "moved.jld2"))
        finally
            delete!(DynamicsKitWorkbench._WORKBENCH_SESSIONS, loaded.id)
        end
        DynamicsKitWorkbench._restore_snapshot!(loaded, older.id)
        @test length(loaded.current_snapshot.branches) == length(older.branches)
        loaded.preview_snapshot = deepcopy(older)
        DynamicsKitWorkbench._apply_preview_snapshot!(loaded)
        applied = DynamicsKitWorkbench._persist_applied_preview_result!(loaded)
        @test isfile(applied) && dirname(applied) == DynamicsKitWorkbench._workbench_result_dir()
        @test sort(readdir(sessions)) == ["moved too.history.$(older.id).jld2", "moved too.jld2"]
        reopened = DynamicsKitWorkbench._load_workbench_session(joinpath(sessions, "moved too.jld2"))
        write(joinpath(sessions, "moved too.history.$(older.id).jld2"), "damaged")
        DynamicsKitWorkbench._WORKBENCH_SESSIONS[reopened.id] = reopened
        try
            @test_logs (:warn, r"Cannot read the history file") match_mode=:any (
                DynamicsKitWorkbench._delete_workbench_session(joinpath(sessions, "moved too.jld2")))
        finally
            delete!(DynamicsKitWorkbench._WORKBENCH_SESSIONS, reopened.id)
        end
        @test isempty(readdir(sessions))
        @test_throws "reserved" DynamicsKitWorkbench._workbench_session_path_for_name("a.history.$(older.id)")
    end

    @testset "Robust-chaos certificate session serialization roundtrip" begin
        @test_throws ArgumentError DynamicsKitWorkbench._run_robust_chaos_analysis(
            henon_map(),
            [1.0, 0.3],
            Dict{String, Any}("paramMin" => 1.0, "paramMax" => 1.0)
        )
        @test_throws ArgumentError DynamicsKitWorkbench._run_robust_chaos_analysis(
            henon_map(),
            [1.0, 0.3],
            Dict{String, Any}("paramMin" => 1.1, "paramMax" => 0.9)
        )

        rc_payload = Dict{String, Any}(
            "analysisType" => "robust_chaos",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.9,
                "paramMax" => 1.05,
                "lyapunovSteps" => 15,
                "lyapunovIterations" => 80,
                "lyapunovTransient" => 50,
                "bfSteps" => 15,
                "bfIterations" => 80,
                "bfTransient" => 50,
                "atlasMaxPeriod" => 2,
                "gridXMin" => -2.0,
                "gridXMax" => 2.0,
                "gridXSteps" => 5,
                "gridYMin" => -1.0,
                "gridYMax" => 1.0,
                "gridYSteps" => 5,
                "basinsMaxPeriod" => 4,
                "basinsPrecision" => 1e-3,
                "rcMinLyapunovPositiveFraction" => 0.9,
                "rcMinLyapunovResolvedFraction" => 0.9,
                "rcMinChaoticBasinFraction" => 0.8,
                "rcMinBasinResolvedFraction" => 0.8,
                "fileCache" => false
            )
        )
        rc_session = DynamicsKitWorkbench._run_workbench_analysis(rc_payload)
        @test rc_session.analysis_type == "robust_chaos"
        @test haskey(rc_session.data, "robust_chaos_certificate")
        @test haskey(rc_session.data, "robust_chaos_evidence")
        @test haskey(rc_session.data, "robust_chaos_atlas_snapshot")
        cert = rc_session.data["robust_chaos_certificate"]
        @test cert isa DynamicsKit.RobustChaosCertificate
        evidence = rc_session.data["robust_chaos_evidence"]
        @test evidence isa DynamicsKit.RobustChaosEvidence
        @test evidence.certificate === cert
        @test size(evidence.basin_classifications) == size(evidence.basins.periodicity)

        payload = DynamicsKitWorkbench._session_payload(rc_session)
        @test payload["plot"]["kind"] == "certificate"
        @test payload["plot"]["evidenceViews"] == ["lyapunov", "atlas", "basins"]
        @test haskey(payload["plot"], "certificate")
        wire = payload["plot"]["certificate"]
        @test haskey(wire, "overallVerdict")
        @test wire["overallVerdict"] isa AbstractString
        @test haskey(wire, "robustnessScore")
        @test haskey(wire, "certificateItems")
        @test haskey(wire, "stableEvidence")
        @test wire["stableEvidence"] isa AbstractVector
        @test all(item -> haskey(item, "layer") && haskey(item, "verdict"), wire["certificateItems"])
        @test all(
            item -> all(haskey(item, key) for key in (
                "branchId", "windowId", "period", "paramMin", "paramMax", "stableSampleCount"
            )),
            wire["stableEvidence"]
        )

        lyapunov_view = DynamicsKitWorkbench._certificate_evidence_session_payload(
            rc_session,
            "lyapunov",
        )
        @test lyapunov_view["analysisType"] == "lyapunov_diagram"
        @test lyapunov_view["plot"]["kind"] == "scatter"
        @test lyapunov_view["evidenceSourceSessionId"] == rc_session.id

        atlas_view = DynamicsKitWorkbench._certificate_evidence_session_payload(
            rc_session,
            "atlas",
        )
        @test atlas_view["analysisType"] == "atlas"
        @test atlas_view["plot"]["kind"] == "overlay"
        @test !isnothing(atlas_view["plot"]["currentSnapshot"])
        @test atlas_view["supportsRefinement"] == false

        basins_view = DynamicsKitWorkbench._certificate_evidence_session_payload(
            rc_session,
            "basins",
        )
        @test basins_view["analysisType"] == "basins"
        @test basins_view["plot"]["kind"] == "heatmap"
        @test basins_view["plot"]["categoricalLabels"] ==
              ["Unresolved", "Chaotic", "Non-chaotic", "Periodic"]
        @test length(basins_view["plot"]["z"]) == size(evidence.basin_classifications, 2)
        @test length(first(basins_view["plot"]["z"])) ==
              size(evidence.basin_classifications, 1)
        @test length(basins_view["plot"]["cellLabels"]) ==
              size(evidence.basin_classifications, 2)
        @test first(first(basins_view["plot"]["cellLabels"])) isa AbstractString
        @test_throws ErrorException DynamicsKitWorkbench._certificate_evidence_session_payload(
            rc_session,
            "unknown",
        )

        lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            DynamicsKitWorkbench._WORKBENCH_SESSIONS[rc_session.id] = rc_session
        end
        evidence_req = DynamicsKitWorkbench.HTTP.Request(
            "GET",
            "/api/runs/$(rc_session.id)/evidence/basins",
        )
        evidence_resp = DynamicsKitWorkbench._api_handler(evidence_req)
        @test evidence_resp.status == 200
        evidence_body = DynamicsKitWorkbench._plain(
            JSON3.read(String(evidence_resp.body)),
        )
        @test evidence_body["session"]["plot"]["kind"] == "heatmap"

        # Session file roundtrip.
        session_path = joinpath(_paths.root, "rc-session.jld2")
        DynamicsKitWorkbench._save_workbench_session(rc_session, session_path)
        @test isfile(session_path)

        loaded = DynamicsKitWorkbench._load_workbench_session(session_path)
        @test loaded.analysis_type == "robust_chaos"
        @test haskey(loaded.data, "robust_chaos_certificate")
        @test haskey(loaded.data, "robust_chaos_evidence")
        @test haskey(loaded.data, "robust_chaos_atlas_snapshot")
        loaded_cert = loaded.data["robust_chaos_certificate"]
        loaded_evidence = loaded.data["robust_chaos_evidence"]
        @test loaded_cert isa DynamicsKit.RobustChaosCertificate
        @test loaded_evidence isa DynamicsKit.RobustChaosEvidence
        @test loaded_cert.overall_verdict == cert.overall_verdict
        @test loaded_cert.robustness_score ≈ cert.robustness_score atol=1e-10
        @test loaded_cert.lyapunov_n_total == cert.lyapunov_n_total
        @test loaded_evidence.lyapunov.params == evidence.lyapunov.params
        @test loaded_evidence.atlas.coverage_summary == evidence.atlas.coverage_summary
        @test loaded_evidence.basins.periodicity == evidence.basins.periodicity
        @test loaded_evidence.basin_classifications == evidence.basin_classifications

        loaded_payload = DynamicsKitWorkbench._session_payload(loaded)
        @test loaded_payload["plot"]["kind"] == "certificate"
        @test loaded_payload["plot"]["evidenceViews"] == ["lyapunov", "atlas", "basins"]

        cert_only = Dict(
            "robust_chaos_certificate" =>
                DynamicsKit.serialize_robust_chaos_certificate(cert),
        )
        @test_throws KeyError DynamicsKitWorkbench._deserialize_session_data(
            "robust_chaos", cert_only)

    end

    @testset "Robust-chaos source-result reuse — atlas layer" begin
        # Run a minimal atlas session to use as source evidence.
        atlas_payload = Dict{String, Any}(
            "analysisType" => "atlas",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.9,
                "paramMax" => 1.05,
                "atlasMaxPeriod" => 2,
                "bfSteps" => 10,
                "bfIterations" => 60,
                "bfTransient" => 40,
                "fileCache" => false
            )
        )
        atlas_session = DynamicsKitWorkbench._run_workbench_analysis(atlas_payload)
        @test atlas_session.analysis_type == "atlas"
        @test haskey(atlas_session.data, "atlas_result")

        # Build a compatible robust-chaos run config pointing at the atlas session.
        rc_run_config = Dict{String, Any}(
            "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.9,
            "paramMax" => 1.05,
            "lyapunovSteps" => 12,
            "lyapunovIterations" => 80,
            "lyapunovTransient" => 50,
            "bfSteps" => 10,
            "bfIterations" => 60,
            "bfTransient" => 40,
            "atlasMaxPeriod" => 2,
            "gridXMin" => -2.0, "gridXMax" => 2.0, "gridXSteps" => 4,
            "gridYMin" => -1.0, "gridYMax" => 1.0, "gridYSteps" => 4,
            "basinsMaxPeriod" => 4,
            "rcMinLyapunovPositiveFraction" => 0.9,
            "rcMinLyapunovResolvedFraction" => 0.9,
            "rcMinChaoticBasinFraction" => 0.8,
            "rcMinBasinResolvedFraction" => 0.8,
            "rcSourceSessionId" => atlas_session.id,
            "fileCache" => false
        )

        sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
        base_params = [1.0, 0.3]

        log_msgs = String[]
        result_data, _ = DynamicsKitWorkbench._run_robust_chaos_analysis(
            sys, base_params, rc_run_config;
            log=msg -> push!(log_msgs, msg),
            system_key="henon",
            system_options=atlas_session.system_options,
            import_source=atlas_session.import_source,
            _source_sessions_override=Dict{String, Any}("session" => atlas_session)
        )

        @test haskey(result_data, "robust_chaos_certificate")
        @test haskey(result_data, "diagnostics")
        sr = result_data["diagnostics"]["sourceReuse"]
        @test get(sr, "reusedLayers", String[]) == ["atlas"]
        @test !any(contains(m, "Atlas reconnaissance started") for m in log_msgs)
        @test any(contains(m, "reusing supplied AtlasResult") for m in log_msgs)
    end

    @testset "Robust-chaos source-result reuse — fallback on incompatible interval" begin
        # Create a fake session with a mismatched interval.
        dummy_atlas = DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
            "analysisType" => "atlas",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.8,   # different from cert interval [0.9, 1.05]
                "paramMax" => 1.1,
                "atlasMaxPeriod" => 2,
                "bfSteps" => 10, "bfIterations" => 60, "bfTransient" => 40,
                "fileCache" => false
            )
        ))

        sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
        base_params = [1.0, 0.3]

        rc_run_config = Dict{String, Any}(
            "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.9, "paramMax" => 1.05,
            "lyapunovSteps" => 12, "lyapunovIterations" => 80, "lyapunovTransient" => 50,
            "bfSteps" => 10, "bfIterations" => 60, "bfTransient" => 40,
            "atlasMaxPeriod" => 2,
            "gridXMin" => -2.0, "gridXMax" => 2.0, "gridXSteps" => 4,
            "gridYMin" => -1.0, "gridYMax" => 1.0, "gridYSteps" => 4,
            "basinsMaxPeriod" => 4,
            "rcMinLyapunovPositiveFraction" => 0.9,
            "rcMinLyapunovResolvedFraction" => 0.9,
            "rcMinChaoticBasinFraction" => 0.8,
            "rcMinBasinResolvedFraction" => 0.8,
            "rcSourceSessionId" => dummy_atlas.id,
            "fileCache" => false
        )

        log_msgs = String[]
        result_data, _ = DynamicsKitWorkbench._run_robust_chaos_analysis(
            sys, base_params, rc_run_config;
            log=msg -> push!(log_msgs, msg),
            _source_sessions_override=Dict{String, Any}("session" => dummy_atlas)
        )

        # Certificate still completes; reuse was skipped.
        @test haskey(result_data, "robust_chaos_certificate")
        @test haskey(result_data, "diagnostics")
        sr = result_data["diagnostics"]["sourceReuse"]
        @test isempty(get(sr, "reusedLayers", String[]))
        @test contains(get(sr, "fallbackReason", ""), "interval")
    end

    @testset "Robust-chaos source-result reuse — fallback on missing session" begin
        sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
        base_params = [1.0, 0.3]

        rc_run_config = Dict{String, Any}(
            "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.9, "paramMax" => 1.05,
            "lyapunovSteps" => 12, "lyapunovIterations" => 80, "lyapunovTransient" => 50,
            "bfSteps" => 10, "bfIterations" => 60, "bfTransient" => 40,
            "atlasMaxPeriod" => 2,
            "gridXMin" => -2.0, "gridXMax" => 2.0, "gridXSteps" => 4,
            "gridYMin" => -1.0, "gridYMax" => 1.0, "gridYSteps" => 4,
            "basinsMaxPeriod" => 4,
            "rcMinLyapunovPositiveFraction" => 0.9,
            "rcMinLyapunovResolvedFraction" => 0.9,
            "rcMinChaoticBasinFraction" => 0.8,
            "rcMinBasinResolvedFraction" => 0.8,
            "rcSourceSessionId" => "nonexistent-session-id",
            "fileCache" => false
        )

        log_msgs = String[]
        result_data, _ = DynamicsKitWorkbench._run_robust_chaos_analysis(
            sys, base_params, rc_run_config;
            log=msg -> push!(log_msgs, msg)
            # no _source_sessions_override — uses empty _WORKBENCH_SESSIONS
        )

        @test haskey(result_data, "robust_chaos_certificate")
        @test haskey(result_data, "diagnostics")
        sr = result_data["diagnostics"]["sourceReuse"]
        @test contains(get(sr, "fallbackReason", ""), "not found")
    end

    @testset "Robust-chaos source-result reuse — rcSourceSessionId persists in session roundtrip" begin
        rc_payload = Dict{String, Any}(
            "analysisType" => "robust_chaos",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.9, "paramMax" => 1.05,
                "lyapunovSteps" => 12, "lyapunovIterations" => 80, "lyapunovTransient" => 50,
                "bfSteps" => 10, "bfIterations" => 60, "bfTransient" => 40,
                "atlasMaxPeriod" => 2,
                "gridXMin" => -2.0, "gridXMax" => 2.0, "gridXSteps" => 4,
                "gridYMin" => -1.0, "gridYMax" => 1.0, "gridYSteps" => 4,
                "basinsMaxPeriod" => 4,
                "rcMinLyapunovPositiveFraction" => 0.9,
                "rcMinLyapunovResolvedFraction" => 0.9,
                "rcMinChaoticBasinFraction" => 0.8,
                "rcMinBasinResolvedFraction" => 0.8,
                "rcSourceSessionId" => "some-source-session-id",
                "fileCache" => false
            )
        )
        rc_session = DynamicsKitWorkbench._run_workbench_analysis(rc_payload)
        @test get(rc_session.run_config, "rcSourceSessionId", nothing) == "some-source-session-id"

        session_path = joinpath(_paths.root, "rc-reuse-session.jld2")
        DynamicsKitWorkbench._save_workbench_session(rc_session, session_path)
        loaded = DynamicsKitWorkbench._load_workbench_session(session_path)
        @test get(loaded.run_config, "rcSourceSessionId", nothing) == "some-source-session-id"
    end
end
end

@testset "Runtime directories honour new and older env var names" begin
    W = DynamicsKitWorkbench
    mktempdir() do dir
        new_dir = joinpath(dir, "new")
        old_dir = joinpath(dir, "old")
        withenv("DYNAMICSKIT_WORKBENCH_SESSION_DIR" => nothing,
                "BIFURCATIONEXPLORER_WORKBENCH_SESSION_DIR" => old_dir) do
            @test W._workbench_session_dir() == normpath(old_dir)
        end
        withenv("DYNAMICSKIT_WORKBENCH_SESSION_DIR" => new_dir,
                "BIFURCATIONEXPLORER_WORKBENCH_SESSION_DIR" => old_dir) do
            @test W._workbench_session_dir() == normpath(new_dir)
        end
        withenv("DYNAMICSKIT_WORKBENCH_VAR_DIR" => dir,
                "DYNAMICSKIT_WORKBENCH_SESSION_DIR" => nothing,
                "BIFURCATIONEXPLORER_WORKBENCH_SESSION_DIR" => nothing) do
            @test W._workbench_session_dir() == normpath(joinpath(dir, "output", "sessions"))
        end
    end
end
