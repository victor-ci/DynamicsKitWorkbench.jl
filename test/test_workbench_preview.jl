with_temp_workbench_dirs() do _paths
@testset "Workbench preview and preset flows" begin
    @testset "Preview refinement: one branch's failure does not abort the others" begin
        # Regression for the bug where Threads.@spawn(...) + fetch in
        # _create_preview_snapshot rethrew the first task's exception and
        # discarded every other branch's result. _safe_branch_preview_result
        # wraps the per-branch work so one period failing converts to a
        # logged failure summary while the rest of the preview proceeds.

        synthetic_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(
                Any[(param=0.1, x1=0.2), (param=0.3, x1=0.4)],
                Any[]
            ),
            5,                       # period — matters for log message
            "synthetic-system",
            :p,
            DynamicsKitWorkbench.now()
        )
        entry = DynamicsKitWorkbench._branch_entry(synthetic_branch; source="test")

        log_path = tempname() * ".log"
        try
            logger = DynamicsKitWorkbench._workbench_logger(log_path)
            failing_work = () -> error("No continuation steps converged for the period-5 branch")
            result = DynamicsKitWorkbench._safe_branch_preview_result(entry, failing_work; log=logger)

            # Failure result preserves the entry and marks the period unchanged.
            @test result.matched == true
            @test result.updated == false
            @test result.period == 5
            @test result.entry === entry
            @test !isnothing(result.summary)
            @test result.summary["status"] == "failed"
            @test result.summary["period"] == 5
            @test result.summary["branchId"] == entry.id
            @test occursin("No continuation steps converged", result.summary["error"])

            # The failure landed in the per-session log file — this was the
            # specific gap that left the log silent at the point of failure
            # in production sessions.
            log_contents = read(log_path, String)
            @test occursin("Preview refinement FAILED for P5", log_contents)
            @test occursin("No continuation steps converged", log_contents)

            # Successful work passes through unchanged.
            success_result = (matched=true, updated=true, period=5, entry=entry,
                              summary=Dict{String, Any}("status" => "ok"))
            @test DynamicsKitWorkbench._safe_branch_preview_result(entry, () -> success_result; log=logger) === success_result

            # TaskFailedException unwrapping: when work() is fetch(task) and the
            # task threw, the failure summary and log must carry the *inner*
            # exception (the original PALC error), not the "TaskFailedException
            # nested task error:" wrapper. The wrapper is noise; the inner
            # message is what a user actually needs to diagnose.
            inner_path = tempname() * ".log"
            try
                inner_logger = DynamicsKitWorkbench._workbench_logger(inner_path)
                throwing_task = Threads.@spawn error("simulated PALC failure 7e3a")
                tfe_result = DynamicsKitWorkbench._safe_branch_preview_result(
                    entry,
                    () -> fetch(throwing_task);
                    log=inner_logger
                )
                @test tfe_result.matched == true
                @test tfe_result.updated == false
                @test tfe_result.summary["status"] == "failed"
                @test occursin("simulated PALC failure 7e3a", tfe_result.summary["error"])
                @test !occursin("TaskFailedException", tfe_result.summary["error"])

                log_contents = read(inner_path, String)
                @test occursin("simulated PALC failure 7e3a", log_contents)
            finally
                isfile(inner_path) && rm(inner_path; force=true)
            end
        finally
            isfile(log_path) && rm(log_path; force=true)
        end
    end


    @testset "Small-ε atlas runs relax continuation tolerances" begin
        sys = vilnius_oscillator(b=30.0, ε=0.07)
        run_config = Dict{String, Any}(
            "ds" => 0.002,
            "dsmin" => 1e-7,
            "newtonTol" => 1e-8,
            "newtonMaxIter" => 30
        )

        DynamicsKitWorkbench._apply_workbench_runtime_overrides!(
            sys,
            [0.2, 30.0, 0.07],
            "atlas",
            run_config
        )

        @test run_config["newtonTol"] >= 1e-6
        @test run_config["newtonMaxIter"] >= 40
        @test run_config["dsmin"] >= 1e-5
    end

    @testset "Radial phase portrait workbench payloads" begin
        radial = radial_oscillator()
        phase_data, phase_snapshot = DynamicsKitWorkbench._run_phase_portrait_analysis(
            radial,
            copy(radial.default_params),
            Dict{String, Any}(
                "phaseTimeStart" => 0.0,
                "phaseTimeStop" => 8.0,
                "phaseTailFraction" => 0.4,
                "phasePoincareCrossings" => 2,
                "phaseMaxSavedPoints" => 24,
                "solver" => "tsit5"
            )
        )
        @test isnothing(phase_snapshot)
        @test phase_data["phase_portrait"] isa PhasePortraitResult
        @test length(phase_data["phase_portrait"].t) <= 24
        phase_session = DynamicsKitWorkbench.WorkbenchSession(
            "phase-test",
            "phase_portrait",
            "radial",
            radial.name,
            radial,
            Dict{String, Any}(),
            Dict{String, Any}(),
            copy(radial.default_params),
            Dict{String, Any}(),
            phase_data,
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )
        phase_plot = DynamicsKitWorkbench._plot_payload(phase_session)
        @test phase_plot["kind"] == "phase_portrait"
        @test "x1" in phase_plot["availableProperties"]

        colpitts_simple_spec = only(filter(spec -> spec["id"] == "colpitts_simple", DynamicsKitWorkbench._workbench_system_specs()))
        phase_preset = only(filter(item -> item["id"] == "colpitts_simple-phase-document", get(colpitts_simple_spec, "analysisPresets", Any[])))
        doc_phase_session = DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
            "analysisType" => "phase_portrait",
            "systemKey" => "colpitts_simple",
            "systemOptions" => deepcopy(phase_preset["systemOptions"]),
            "runConfig" => deepcopy(phase_preset["runConfig"])
        ))
        @test doc_phase_session.analysis_type == "phase_portrait"
        @test doc_phase_session.system_options["V3"] == 2.5
        @test doc_phase_session.system_options["R1"] == 400.0
        @test doc_phase_session.base_params ≈ [53e-9, 53e-9, 200.0, 3.0, 0.0]
        @test doc_phase_session.run_config["phaseTimeStop"] == 0.01
        @test doc_phase_session.run_config["phaseTailFraction"] == 0.05
        @test length(doc_phase_session.data["phase_portrait"].t) > 0
        @test size(doc_phase_session.data["phase_portrait"].trajectory, 2) == 3

        unlabeled_phase = PhasePortraitResult(
            copy(phase_data["phase_portrait"].t),
            copy(phase_data["phase_portrait"].trajectory),
            copy(phase_data["phase_portrait"].poincare_points),
            copy(phase_data["phase_portrait"].params),
            phase_data["phase_portrait"].system_name,
            Symbol[],
            phase_data["phase_portrait"].timestamp
        )
        unlabeled_session = DynamicsKitWorkbench.WorkbenchSession(
            "phase-unlabeled-test",
            "phase_portrait",
            "radial",
            radial.name,
            radial,
            Dict{String, Any}(),
            Dict{String, Any}(),
            copy(radial.default_params),
            Dict{String, Any}(),
            Dict("phase_portrait" => unlabeled_phase),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )
        unlabeled_plot = DynamicsKitWorkbench._plot_payload(unlabeled_session)
        @test unlabeled_plot["stateLabels"] == ["x1", "x2"]
        @test unlabeled_plot["trajectory"]["x"] == Float64[unlabeled_phase.trajectory[:, 1]...]
        @test unlabeled_plot["trajectory"]["y"] == Float64[unlabeled_phase.trajectory[:, 2]...]
        serialized_phase = DynamicsKitWorkbench._serialize_session_data(phase_session)
        restored_phase = DynamicsKitWorkbench._deserialize_session_data("phase_portrait", serialized_phase)
        @test restored_phase["phase_portrait"] isa PhasePortraitResult

    end

    @testset "Atlas runs round-trip through workbench payloads and persistence" begin
        atlas_payload = henon_atlas_payload()

        atlas_session = DynamicsKitWorkbench._run_workbench_analysis(atlas_payload)
        @test atlas_session.analysis_type == "atlas"
        @test !isnothing(atlas_session.current_snapshot)
        @test atlas_session.current_snapshot.label == "Initial atlas"
        @test atlas_session.data["atlas_result"] isa AtlasResult
        @test atlas_session.data["brute_force"] isa BruteForceResult
        @test !isempty(atlas_session.current_snapshot.branches)
        @test atlas_session.data["map_special_points"] isa AbstractDict
        @test Set(keys(atlas_session.data["map_special_points"])) ==
              Set(entry.id for entry in atlas_session.current_snapshot.branches)

        atlas_payload_out = DynamicsKitWorkbench._session_payload(atlas_session)
        @test atlas_payload_out["supportsRefinement"] == true
        @test atlas_payload_out["plot"]["kind"] == "overlay"
        @test haskey(atlas_payload_out["plot"], "atlas")
        @test atlas_payload_out["atlasWindowCount"] == length(atlas_session.data["atlas_result"].windows)
        @test atlas_payload_out["atlasGapCount"] == length(atlas_session.data["atlas_result"].gaps)
        @test atlas_payload_out["atlasCoverageSummary"]["windowCount"] == length(atlas_session.data["atlas_result"].windows)
        @test occursin("Branch atlas", atlas_payload_out["plot"]["layout"]["title"])
        @test haskey(atlas_payload_out["plot"]["atlas"], "windows")
        @test haskey(atlas_payload_out["plot"]["atlas"], "gaps")
        @test haskey(atlas_payload_out["plot"]["atlas"], "seedPoints")
        @test haskey(atlas_payload_out["plot"]["atlas"], "coverageSummary")
        # `diagnostics` is no longer in the default payload — large per-window
        # debug info that the frontend never consumes. The atlas result on
        # the session retains it; the field is just omitted from the wire
        # payload to keep /api/runs/:id responses small.
        @test !haskey(atlas_payload_out["plot"]["atlas"], "diagnostics")
        @test !isempty(atlas_session.data["atlas_result"].diagnostics)   # still on the result object
        @test atlas_payload_out["diagnostics"]["branchSwitchingRequested"] == false
        @test atlas_payload_out["diagnostics"]["branchSwitchingApplied"] == false
        @test atlas_payload_out["diagnostics"]["branchSwitchingStatus"] == "disabled"
        @test atlas_payload_out["diagnostics"]["neighborSeedReuseRequested"] == false
        @test atlas_payload_out["diagnostics"]["neighborSeedReuseApplied"] == false

        branch_entry = first(atlas_session.current_snapshot.branches)
        @test startswith(branch_entry.source, "atlas-")
        @test haskey(branch_entry.metadata, "windowId")
        @test haskey(branch_entry.metadata, "coverageScore")
        @test haskey(branch_entry.metadata, "seedParam")
        @test haskey(branch_entry.metadata, "reconConfidence")

        if !isempty(atlas_payload_out["plot"]["atlas"]["windows"])
            window_payload = first(atlas_payload_out["plot"]["atlas"]["windows"])
            @test haskey(window_payload, "id")
            @test haskey(window_payload, "period")
            @test haskey(window_payload, "paramMin")
            @test haskey(window_payload, "paramMax")
            @test haskey(window_payload, "status")
            @test haskey(window_payload, "diagnostics")
        end

        if !isempty(atlas_payload_out["plot"]["atlas"]["gaps"])
            gap_payload = first(atlas_payload_out["plot"]["atlas"]["gaps"])
            @test haskey(gap_payload, "id")
            @test haskey(gap_payload, "reason")
            @test haskey(gap_payload, "retryable")
            @test haskey(gap_payload, "depth")
            @test haskey(gap_payload, "diagnostics")
        end

        if !isempty(atlas_payload_out["plot"]["atlas"]["seedPoints"])
            seed_payload = first(atlas_payload_out["plot"]["atlas"]["seedPoints"])
            @test haskey(seed_payload, "id")
            @test haskey(seed_payload, "period")
            @test haskey(seed_payload, "x")
            @test haskey(seed_payload, "y")
            @test haskey(seed_payload, "param")
            @test haskey(seed_payload, "source")
            @test haskey(seed_payload, "confidence")
        end

        serialized = DynamicsKitWorkbench._serialize_workbench_session(atlas_session)
        restored = DynamicsKitWorkbench._deserialize_workbench_session(serialized)
        @test restored.analysis_type == "atlas"
        @test restored.data["atlas_result"] isa AtlasResult
        @test length(restored.data["atlas_result"].windows) == length(atlas_session.data["atlas_result"].windows)
        @test length(restored.data["atlas_result"].branch_records) == length(atlas_session.data["atlas_result"].branch_records)
        @test length(restored.current_snapshot.branches) == length(atlas_session.current_snapshot.branches)
        @test restored.current_snapshot.branches[1].metadata["windowId"] == branch_entry.metadata["windowId"]
        @test restored.current_snapshot.branches[1].metadata["coverageScore"] == branch_entry.metadata["coverageScore"]
        @test restored.data["diagnostics"]["branchSwitchingRequested"] == atlas_session.data["diagnostics"]["branchSwitchingRequested"]
        @test Set(keys(restored.data["map_special_points"])) ==
              Set(entry.id for entry in restored.current_snapshot.branches)

        branch_points = atlas_session.current_snapshot.branches[1].branch.branch.branch
        pmin = minimum(pt.param for pt in branch_points)
        pmax = maximum(pt.param for pt in branch_points)
        preview = DynamicsKitWorkbench._create_preview_snapshot(atlas_session, Dict(
            "selection" => Dict(
                "xMin" => pmin,
                "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3))
            ),
            "periods" => [1],
            "autoFactor" => true
        ))
        @test preview isa DynamicsKitWorkbench.WorkbenchSnapshot
        @test length(preview.branches) == length(atlas_session.current_snapshot.branches)
        @test all(get(item, "paramName", "") == "a" for item in preview.refinement_summary)
        @test all(haskey(atlas_session.data["map_special_points"], entry.id) for entry in preview.branches)
    end

    @testset "Preview discovery can add branches in a selected region without existing intersections" begin
        payload = Dict(
            "analysisType" => "atlas",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.0,
                "paramMax" => 0.25,
                "periods" => [1],
                "skeletonParams" => [0.1, 0.18],
                "bfSteps" => 16,
                "bfIterations" => 80,
                "bfTransient" => 50,
                "nInitial" => 6,
                "ds" => 0.01,
                "dsmax" => 0.03,
                "dsmin" => 1e-6,
                "maxSteps" => 160,
                "newtonTol" => 1e-10,
                "newtonMaxIter" => 30,
                "maxIter" => 30,
                "tol" => 1e-10,
                "maxBranchesPerPeriod" => 2,
                "signatureParamTol" => 1e-2,
                "signatureStateTol" => 0.3,
                "threaded" => false,
                "cacheSalt" => string(time_ns())
            )
        )

        session = DynamicsKitWorkbench._run_workbench_analysis(payload)
        session.current_snapshot = DynamicsKitWorkbench.WorkbenchSnapshot(
            "empty-preview-source",
            "Empty source",
            DynamicsKitWorkbench.WorkbenchBranchEntry[],
            DynamicsKitWorkbench.Dates.now(),
            Dict{String, Any}[]
        )

        preview = DynamicsKitWorkbench._create_preview_snapshot(session, Dict(
            "selection" => Dict("xMin" => 0.05, "xMax" => 0.20, "yMin" => -2.0, "yMax" => 2.0),
            "periods" => [1],
            "autoFactor" => false,
            "factor" => 4.0
        ))

        @test preview isa DynamicsKitWorkbench.WorkbenchSnapshot
        @test !isempty(preview.branches)
        @test any(entry -> entry.source == "preview-added", preview.branches)
        @test any(item -> get(item, "mode", "") == "discover" && get(item, "addedCount", 0) >= 1, preview.refinement_summary)

        if Threads.nthreads() > 1
            preview_signature(entry) = (
                entry.branch.period,
                round(minimum(pt.param for pt in entry.branch.branch.branch); digits=3),
                round(maximum(pt.param for pt in entry.branch.branch.branch); digits=3),
                round(sum(getproperty(pt, :x1) for pt in entry.branch.branch.branch) / length(entry.branch.branch.branch); digits=3)
            )
            discovery_summary_signature(snapshot) = sort([
                (
                    get(item, "period", 0),
                    Tuple(round.(Float64.(get(item, "skeletonParams", Any[])); digits=6)),
                    get(item, "candidateCount", 0),
                    get(item, "addedCount", 0),
                    get(item, "skippedDuplicates", 0),
                    length(get(item, "errors", Any[]))
                )
                for item in snapshot.refinement_summary if get(item, "mode", "") == "discover"
            ])

            threaded_session = DynamicsKitWorkbench._run_workbench_analysis(payload)
            threaded_session.current_snapshot = DynamicsKitWorkbench.WorkbenchSnapshot(
                "empty-preview-threaded-source",
                "Empty threaded source",
                DynamicsKitWorkbench.WorkbenchBranchEntry[],
                DynamicsKitWorkbench.Dates.now(),
                Dict{String, Any}[]
            )
            threaded_session.run_config["threaded"] = true
            threaded_session.run_config["discoveryMaxConcurrentJobs"] = 2
            threaded_preview = DynamicsKitWorkbench._create_preview_snapshot(threaded_session, Dict(
                "selection" => Dict("xMin" => 0.05, "xMax" => 0.20, "yMin" => -2.0, "yMax" => 2.0),
                "periods" => [1, 2],
                "autoFactor" => false,
                "factor" => 4.0
            ))
            # _create_preview_snapshot derives its own logger from the session's
            # log_file (so preview runs are registered with the same
            # active-log/abort mechanism as a full run); read the file back
            # instead of injecting a log collector.
            threaded_logs = readlines(threaded_session.log_file)

            serial_multi_period_session = DynamicsKitWorkbench._run_workbench_analysis(payload)
            serial_multi_period_session.current_snapshot = DynamicsKitWorkbench.WorkbenchSnapshot(
                "empty-preview-serial-source",
                "Empty serial source",
                DynamicsKitWorkbench.WorkbenchBranchEntry[],
                DynamicsKitWorkbench.Dates.now(),
                Dict{String, Any}[]
            )
            serial_multi_period_preview = DynamicsKitWorkbench._create_preview_snapshot(serial_multi_period_session, Dict(
                "selection" => Dict("xMin" => 0.05, "xMax" => 0.20, "yMin" => -2.0, "yMax" => 2.0),
                "periods" => [1, 2],
                "autoFactor" => false,
                "factor" => 4.0
            ))
            serial_multi_period_logs = readlines(serial_multi_period_session.log_file)

            @test any(msg -> occursin("Selection discovery execution plan:", msg) && occursin("threadedJobs=true", msg) && occursin("workerCount=2", msg), threaded_logs)
            @test any(msg -> occursin("Selection discovery execution plan:", msg) && occursin("threadedJobs=false", msg) && occursin("workerCount=1", msg), serial_multi_period_logs)
            @test sort(preview_signature.(threaded_preview.branches)) == sort(preview_signature.(serial_multi_period_preview.branches))
            @test discovery_summary_signature(threaded_preview) == discovery_summary_signature(serial_multi_period_preview)
        end
    end

    @testset "Refinement preview modes and runtime accounting" begin
        payload = Dict(
            "analysisType" => "atlas",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.0,
                "paramMax" => 0.25,
                "periods" => [1],
                "skeletonParams" => [0.1, 0.18],
                "bfSteps" => 16,
                "bfIterations" => 80,
                "bfTransient" => 50,
                "nInitial" => 6,
                "ds" => 0.01,
                "dsmax" => 0.03,
                "dsmin" => 1e-6,
                "maxSteps" => 160,
                "newtonTol" => 1e-10,
                "newtonMaxIter" => 30,
                "maxIter" => 30,
                "tol" => 1e-10,
                "maxBranchesPerPeriod" => 2,
                "signatureParamTol" => 1e-2,
                "signatureStateTol" => 0.3,
                "threaded" => false,
                "cacheSalt" => string(time_ns())
            )
        )

        session = DynamicsKitWorkbench._run_workbench_analysis(payload)
        session.current_snapshot = DynamicsKitWorkbench.WorkbenchSnapshot(
            "empty-preview-source-2",
            "Empty source",
            DynamicsKitWorkbench.WorkbenchBranchEntry[],
            DynamicsKitWorkbench.Dates.now(),
            Dict{String, Any}[]
        )
        @test_throws ErrorException DynamicsKitWorkbench._create_preview_snapshot(session, Dict(
            "selection" => Dict("xMin" => 0.05, "xMax" => 0.20, "yMin" => -2.0, "yMax" => 2.0),
            "periods" => [1],
            "discoverMissingPeriods" => false,
            "autoFactor" => false,
            "factor" => 4.0
        ))

        branch_session = DynamicsKitWorkbench._run_workbench_analysis(payload)
        branch_entry = first(branch_session.current_snapshot.branches)
        bounds = DynamicsKitWorkbench._branch_param_bounds(branch_entry.branch)
        @test !isnothing(bounds)
        pmin, pmax = bounds
        extension_intervals = DynamicsKitWorkbench._branch_extension_intervals(
            branch_entry.branch,
            (xMin=pmin - 0.02, xMax=pmax + 0.02, yMin=-2.0, yMax=2.0)
        )
        @test !isempty(extension_intervals)
        @test (pmin - 0.02, pmin) in extension_intervals
        @test (pmax, pmax + 0.02) in extension_intervals
        @test DynamicsKitWorkbench._oriented_refinement_interval(branch_entry.branch, pmin - 0.02, pmin) == (pmin, pmin - 0.02)
        refinement_intervals = DynamicsKitWorkbench._branch_refinement_intervals(
            branch_entry.branch,
            (xMin=pmin - 0.02, xMax=pmax + 0.02, yMin=-2.0, yMax=2.0)
        )
        @test (pmin, pmax) in refinement_intervals
        @test (pmin - 0.02, pmin) in refinement_intervals
        @test (pmax, pmax + 0.02) in refinement_intervals

        extend_preview = DynamicsKitWorkbench._create_preview_snapshot(branch_session, Dict(
            "selection" => Dict("xMin" => pmin - 0.02, "xMax" => pmax + 0.02, "yMin" => -2.0, "yMax" => 2.0),
            "periods" => [branch_entry.branch.period],
            "discoverMissingPeriods" => false,
            "extendExistingOnly" => true,
            "autoFactor" => false,
            "factor" => 4.0
        ))
        @test any(item -> get(item, "mode", "") == "extend", extend_preview.refinement_summary)

        if Threads.nthreads() > 1
            preview_signature(entry) = (
                entry.branch.period,
                round(minimum(pt.param for pt in entry.branch.branch.branch); digits=3),
                round(maximum(pt.param for pt in entry.branch.branch.branch); digits=3),
                round(sum(getproperty(pt, :x1) for pt in entry.branch.branch.branch) / length(entry.branch.branch.branch); digits=3)
            )

            interval_threaded_session = DynamicsKitWorkbench._run_workbench_analysis(payload)
            interval_threaded_session.run_config["threaded"] = true
            threaded_extend_preview = DynamicsKitWorkbench._create_preview_snapshot(interval_threaded_session, Dict(
                "selection" => Dict("xMin" => pmin - 0.02, "xMax" => pmax + 0.02, "yMin" => -2.0, "yMax" => 2.0),
                "periods" => [branch_entry.branch.period],
                "discoverMissingPeriods" => false,
                "extendExistingOnly" => true,
                "autoFactor" => false,
                "factor" => 4.0
            ))
            @test sort(preview_signature.(threaded_extend_preview.branches)) == sort(preview_signature.(extend_preview.branches))

            branch_parallel_session = DynamicsKitWorkbench._run_workbench_analysis(payload)
            original_entry = first(branch_parallel_session.current_snapshot.branches)
            duplicate_entry = DynamicsKitWorkbench._branch_entry(
                original_entry.branch;
                source=original_entry.source,
                notes=copy(original_entry.notes),
                metadata=copy(original_entry.metadata)
            )
            duplicate_entry.id = "duplicate-preview-branch"
            branch_parallel_session.current_snapshot = DynamicsKitWorkbench.WorkbenchSnapshot(
                "parallel-preview-source",
                "Parallel source",
                [original_entry, duplicate_entry],
                DynamicsKitWorkbench.Dates.now(),
                Dict{String, Any}[]
            )

            serial_branch_preview = DynamicsKitWorkbench._create_preview_snapshot(branch_parallel_session, Dict(
                "selection" => Dict("xMin" => pmin, "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3)), "yMin" => -2.0, "yMax" => 2.0),
                "periods" => [original_entry.branch.period],
                "discoverMissingPeriods" => false,
                "extendExistingOnly" => false,
                "autoFactor" => false,
                "factor" => 4.0
            ))
            branch_parallel_session.run_config["threaded"] = true
            threaded_branch_preview = DynamicsKitWorkbench._create_preview_snapshot(branch_parallel_session, Dict(
                "selection" => Dict("xMin" => pmin, "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3)), "yMin" => -2.0, "yMax" => 2.0),
                "periods" => [original_entry.branch.period],
                "discoverMissingPeriods" => false,
                "extendExistingOnly" => false,
                "autoFactor" => false,
                "factor" => 4.0
            ))
            @test sort(preview_signature.(threaded_branch_preview.branches)) == sort(preview_signature.(serial_branch_preview.branches))
            @test count(item -> get(item, "mode", "") == "refine", threaded_branch_preview.refinement_summary) == 2
        end

        branch_session.preview_snapshot = extend_preview
        branch_session.preview_runtime_ms = 125.0
        preview_payload = DynamicsKitWorkbench._session_payload(branch_session)
        @test preview_payload["analysisRuntimeMs"] ≈ branch_session.analysis_runtime_ms + 125.0

        applied_runtime_before = branch_session.analysis_runtime_ms
        DynamicsKitWorkbench._apply_preview_snapshot!(branch_session)
        @test isnothing(branch_session.preview_snapshot)
        @test branch_session.preview_runtime_ms == 0.0
        @test branch_session.analysis_runtime_ms ≈ applied_runtime_before + 125.0

        branch_session.preview_snapshot = extend_preview
        branch_session.preview_runtime_ms = 75.0
        DynamicsKitWorkbench._discard_preview_snapshot!(branch_session)
        @test isnothing(branch_session.preview_snapshot)
        @test branch_session.preview_runtime_ms == 0.0
    end

    @testset "Preview registers the same busy/abort/progress mechanism as a full run" begin
        atlas_payload = henon_atlas_payload()
        session = DynamicsKitWorkbench._run_workbench_analysis(atlas_payload)
        branch_points = session.current_snapshot.branches[1].branch.branch.branch
        pmin = minimum(pt.param for pt in branch_points)
        pmax = maximum(pt.param for pt in branch_points)
        selection_payload = Dict(
            "selection" => Dict("xMin" => pmin, "xMax" => min(pmax, pmin + max((pmax - pmin) / 4, 1e-3))),
            "periods" => [1],
            "autoFactor" => true
        )

        DynamicsKitWorkbench._clear_workbench_active_log()
        DynamicsKitWorkbench._reset_workbench_abort()

        other_log = joinpath(_paths.logs, "other-active.log")
        mkpath(dirname(other_log))
        write(other_log, "")
        @test DynamicsKitWorkbench._begin_workbench_active_log(other_log)
        try
            busy_error = try
                DynamicsKitWorkbench._create_preview_snapshot(session, selection_payload)
                nothing
            catch err
                err
            end
            @test busy_error isa DynamicsKitWorkbench.WorkbenchBusyError
            busy_message = busy_error isa DynamicsKitWorkbench.WorkbenchBusyError ?
                           sprint(showerror, busy_error) : ""
            @test occursin("run or preview", busy_message)
        finally
            DynamicsKitWorkbench._clear_workbench_active_log(other_log)
            DynamicsKitWorkbench._reset_workbench_abort()
        end

        seen_active = false
        preview = DynamicsKitWorkbench._create_preview_snapshot(session, selection_payload; on_active=() -> begin
            seen_active = DynamicsKitWorkbench._get_workbench_active_log() == session.log_file
        end)
        @test seen_active
        @test preview isa DynamicsKitWorkbench.WorkbenchSnapshot
        preview_logs = readlines(session.log_file)
        @test any(msg -> occursin("[PHASE] Starting preview", msg), preview_logs)
        @test any(msg -> occursin("[PHASE] Finalising", msg), preview_logs)
        @test isempty(DynamicsKitWorkbench._get_workbench_active_log())
        @test DynamicsKitWorkbench._workbench_abort_requested() == false

        # Abort: requesting a stop mid-preview raises WorkbenchAbortedError
        # (translated by the route into {"aborted": true}, exactly like a full
        # run) and still leaves the busy/abort bookkeeping clean afterward.
        @test_throws DynamicsKitWorkbench.WorkbenchAbortedError DynamicsKitWorkbench._create_preview_snapshot(
            session, selection_payload; on_active=() -> DynamicsKitWorkbench._request_workbench_abort()
        )
        abort_logs = readlines(session.log_file)
        @test any(msg -> occursin("[PHASE] Aborted", msg), abort_logs)
        @test isempty(DynamicsKitWorkbench._get_workbench_active_log())
        @test DynamicsKitWorkbench._workbench_abort_requested() == false
    end

    @testset "Atlas presets are available and the Hénon preset runs" begin
        henon_spec = only(filter(spec -> spec["id"] == "henon", DynamicsKitWorkbench._workbench_system_specs()))
        henon_preset = only(filter(item -> item["id"] == "henon-atlas-low-period", get(henon_spec, "analysisPresets", Any[])))
        @test henon_preset["analysisType"] == "atlas"

        preset_payload = Dict(
            "analysisType" => henon_preset["analysisType"],
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(Dict{String, Any}(henon_preset["runConfig"]), Dict("cacheSalt" => string(time_ns())))
        )
        preset_session = DynamicsKitWorkbench._run_workbench_analysis(preset_payload)
        @test preset_session.analysis_type == "atlas"
        @test !isnothing(preset_session.current_snapshot)
        @test !isempty(preset_session.current_snapshot.branches)
        @test preset_session.data["atlas_result"] isa AtlasResult
    end

end
end
