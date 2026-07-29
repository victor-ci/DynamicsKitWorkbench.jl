using JSON3

with_temp_workbench_dirs() do _paths
@testset "Workbench cache and API helpers" begin
    wait_for_cache_write(session; timeout_s=30.0) = isnothing(session.result_file) ? nothing : DynamicsKitWorkbench._wait_for_cache_write(session.result_file; timeout_s=timeout_s)
    @testset "Heatmap result grids preserve matrix shape through serialization" begin
        basins = BasinsResult(
            [0.0, 0.5],
            [1.0, 1.5, 2.0],
            [1 2 0; 3 4 5],
            0.2,
            5,
            "Mock basins",
            DynamicsKitWorkbench.Dates.now(),
            2,
            1,
            [0.25, -0.25]
        )
        restored_basins = DynamicsKitWorkbench._deserialize_basins_result(DynamicsKitWorkbench._serialize_basins_result(basins))
        @test size(restored_basins.periodicity) == size(basins.periodicity)
        @test restored_basins.periodicity == basins.periodicity
        @test restored_basins.x_index == basins.x_index
        @test restored_basins.y_index == basins.y_index
        @test restored_basins.ic_template == basins.ic_template
        @test restored_basins.compute_backend == :cpu

        # Legacy sessions predate the computeBackend key; a missing key defaults to :cpu.
        legacy_basins_data = DynamicsKitWorkbench._serialize_basins_result(basins)
        delete!(legacy_basins_data, "computeBackend")
        @test DynamicsKitWorkbench._deserialize_basins_result(legacy_basins_data).compute_backend == :cpu

        cuda_basins_data = DynamicsKitWorkbench._serialize_basins_result(basins)
        cuda_basins_data["computeBackend"] = "cuda"
        @test DynamicsKitWorkbench._deserialize_basins_result(cuda_basins_data).compute_backend == :cuda

        invalid_basins_data = DynamicsKitWorkbench._serialize_basins_result(basins)
        invalid_basins_data["computeBackend"] = "attacker-controlled-backend"
        @test_throws ArgumentError DynamicsKitWorkbench._deserialize_basins_result(invalid_basins_data)

        field = LyapunovFieldResult(
            [0.1, 0.2, 0.3],
            [10.0, 20.0],
            [-0.2 0.0; 0.1 0.3; 0.4 0.6],
            [1 3; 2 2; 2 2],
            [1 1; 1 1; 1 1],
            [12 12; 12 12; 12 12],
            1e-3,
            "Mock map",
            (:a, :b),
            DynamicsKitWorkbench.Dates.now()
        )

        bif_map = BifurcationMapResult(
            [0.1, 0.2, 0.3],
            [10.0, 20.0],
            [0 1; 2 3; 4 5],
            5,
            "Mock map",
            (:a, :b),
            DynamicsKitWorkbench.Dates.now();
            lyapunov=field
        )
        restored_map = DynamicsKitWorkbench._deserialize_map_result(DynamicsKitWorkbench._serialize_map_result(bif_map))
        @test size(restored_map.periodicity) == size(bif_map.periodicity)
        @test restored_map.periodicity == bif_map.periodicity
        @test !isnothing(restored_map.lyapunov)
        @test restored_map.lyapunov.exponents == field.exponents
        @test restored_map.compute_backend == :cpu
    end

    @testset "Analysis runtime is recorded and serialized" begin
        cache_salt = string(time_ns())
        payload_input = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0),
                "bifurcationParam" => "a",
                "paramMin" => 1.0,
                "paramMax" => 1.02,
                "bfSteps" => 3,
                "bfIterations" => 30,
                "bfTransient" => 20,
                "cacheSalt" => cache_salt
            )
        )
        session = DynamicsKitWorkbench._run_workbench_analysis(payload_input)
        cache_entry = wait_for_cache_write(session)

        payload = DynamicsKitWorkbench._session_payload(session)
        @test haskey(payload, "analysisRuntimeMs")
        @test payload["analysisRuntimeMs"] >= 0.0
        @test haskey(payload, "logFile")
        @test haskey(payload, "resultFile")
        @test haskey(payload, "cacheHit")
        @test haskey(payload, "cacheKey")
        @test !isnothing(session.log_file)
        @test isfile(session.log_file)
        @test !isnothing(session.result_file)
        @test !isnothing(cache_entry)
        @test cache_entry.status == :complete
        @test isfile(session.result_file)
        @test session.cache_hit == false
        @test payload["logFile"] == session.log_file
        @test payload["resultFile"] == session.result_file
        @test payload["cacheHit"] == false
        @test haskey(payload, "cacheWriteStatus")
        @test payload["cacheWriteStatus"]["status"] == "complete"
        @test payload["cacheKey"] == session.cache_key

        session.ui_state = Dict{String, Any}(
            "plotControls" => Dict{String, Any}("mode" => "diagnostics", "hiddenSources" => Dict("refined" => true)),
            "selectedPeriods" => [1, 2]
        )
        payload = DynamicsKitWorkbench._session_payload(session)
        @test payload["uiState"]["plotControls"]["mode"] == "diagnostics"
        @test payload["uiState"]["selectedPeriods"] == [1, 2]

        serialized = DynamicsKitWorkbench._serialize_workbench_session(session)
        @test serialized["analysis_runtime_ms"] ≈ session.analysis_runtime_ms
        @test serialized["log_file"] == session.log_file
        @test serialized["result_file"] == session.result_file
        @test serialized["cache_key"] == session.cache_key
        @test serialized["cache_hit"] == session.cache_hit
        @test serialized["ui_state"]["plotControls"]["hiddenSources"]["refined"] == true

        restored = DynamicsKitWorkbench._deserialize_workbench_session(serialized)
        @test restored.analysis_runtime_ms ≈ session.analysis_runtime_ms
        @test restored.log_file == session.log_file
        @test restored.result_file == session.result_file
        @test restored.cache_key == session.cache_key
        @test restored.cache_hit == session.cache_hit
        @test restored.ui_state["plotControls"]["mode"] == "diagnostics"
        @test restored.ui_state["selectedPeriods"] == [1, 2]

        cached = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(payload_input))
        @test cached.cache_hit == true
        @test cached.result_file == session.result_file
        @test cached.cache_key == session.cache_key
    end

    @testset "Abort endpoint and clean abort response" begin
        parse_body(resp) = DynamicsKitWorkbench._plain(JSON3.read(String(resp.body)))
        abort_req = DynamicsKitWorkbench.HTTP.Request("POST", "/api/runs/abort")

        DynamicsKitWorkbench._clear_workbench_active_log()
        DynamicsKitWorkbench._reset_workbench_abort()
        @test parse_body(DynamicsKitWorkbench._api_handler(abort_req))["requested"] == false

        active_log = joinpath(_paths.logs, "manual-active.log")
        mkpath(dirname(active_log))
        write(active_log, "")
        @test DynamicsKitWorkbench._begin_workbench_active_log(active_log) == true
        try
            @test parse_body(DynamicsKitWorkbench._api_handler(abort_req))["requested"] == true
            @test DynamicsKitWorkbench._workbench_abort_requested() == true
        finally
            DynamicsKitWorkbench._clear_workbench_active_log(active_log)
            DynamicsKitWorkbench._reset_workbench_abort()
        end

        run_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.3, "b" => 0.3),
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.0,
                "mapAMax" => 1.2,
                "mapASteps" => 48,
                "mapBMin" => 0.0,
                "mapBMax" => 0.35,
                "mapBSteps" => 48,
                "mapIterations" => 90,
                "mapTransient" => 70,
                "mapMaxPeriod" => 8,
                "fileCache" => false,
                "cacheSalt" => string(time_ns())
            )
        )
        run_req = DynamicsKitWorkbench.HTTP.Request(
            "POST",
            "/api/runs",
            ["Content-Type" => "application/json"],
            JSON3.write(run_payload)
        )

        sessions_before = lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            Set(keys(DynamicsKitWorkbench._WORKBENCH_SESSIONS))
        end
        response_task = @async DynamicsKitWorkbench._api_handler(run_req)
        active_seen = false
        deadline = time() + 10.0
        while time() < deadline
            if !isempty(DynamicsKitWorkbench._get_workbench_active_log())
                active_seen = true
                break
            end
            istaskdone(response_task) && break
            sleep(0.01)
        end
        @test active_seen
        @test parse_body(DynamicsKitWorkbench._api_handler(abort_req))["requested"] == true

        run_response = fetch(response_task)
        run_body = parse_body(run_response)
        @test run_body["aborted"] == true
        @test !haskey(run_body, "session")
        sessions_after = lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            Set(keys(DynamicsKitWorkbench._WORKBENCH_SESSIONS))
        end
        @test sessions_after == sessions_before
        @test isempty(DynamicsKitWorkbench._get_workbench_active_log())
        @test DynamicsKitWorkbench._workbench_abort_requested() == false
    end

    @testset "Backend heatmap export route returns PNG and rejects unsupported plots" begin
        parse_body(resp) = DynamicsKitWorkbench._plain(JSON3.read(String(resp.body)))
        map_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 1.0,
                "mapAMax" => 1.02,
                "mapASteps" => 4,
                "mapBMin" => 0.28,
                "mapBMax" => 0.3,
                "mapBSteps" => 4,
                "mapIterations" => 40,
                "mapTransient" => 20,
                "mapMaxPeriod" => 6,
                "mapLyapunovEnabled" => true,
                "mapLyapunovIterations" => 18,
                "mapLyapunovTransient" => 12,
                "fileCache" => false,
                "cacheSalt" => string(time_ns())
            )
        )
        map_session = DynamicsKitWorkbench._run_workbench_analysis(map_payload)
        lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            DynamicsKitWorkbench._WORKBENCH_SESSIONS[map_session.id] = map_session
        end

        export_payload = Dict(
            "format" => "png",
            "theme" => "light",
            "stylePreset" => "paper_filled",
            "heatmapView" => "period",
            "width" => 900,
            "height" => 600,
            "scale" => 1.0,
            "labels" => Dict(
                "title" => "Exported map",
                "x" => "a",
                "y" => "b",
                "colorbar" => "Period"
            )
        )
        export_req = DynamicsKitWorkbench.HTTP.Request(
            "POST",
            "/api/runs/$(map_session.id)/export",
            ["Content-Type" => "application/json"],
            JSON3.write(export_payload)
        )
        export_resp = DynamicsKitWorkbench._api_handler(export_req)
        @test export_resp.status == 200
        @test any(h -> first(h) == "Content-Type" && last(h) == "image/png", export_resp.headers)
        @test any(h -> first(h) == "Content-Disposition" && occursin(".png", last(h)), export_resp.headers)
        @test any(h -> first(h) == "Content-Disposition" && occursin("henon_map_bifurcation_map_period.png", last(h)), export_resp.headers)
        @test length(export_resp.body) > 8
        @test export_resp.body[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
        @test isempty(DynamicsKitWorkbench._get_workbench_active_log())

        export_controls = DynamicsKitWorkbench._workbench_export_controls(export_payload, map_session)
        export_plot = DynamicsKitWorkbench._build_backend_heatmap_export_plot(map_session, export_controls)
        @test haskey(export_plot.subplots[1].attr, :colorbar)
        @test get(export_plot.subplots[1].attr, :colorbar, false) != false

        brute_force_payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0),
                "bifurcationParam" => "a",
                "paramMin" => 1.0,
                "paramMax" => 1.02,
                "bfSteps" => 3,
                "bfIterations" => 24,
                "bfTransient" => 16,
                "fileCache" => false,
                "cacheSalt" => string(time_ns())
            )
        )
        brute_force_session = DynamicsKitWorkbench._run_workbench_analysis(brute_force_payload)
        lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            DynamicsKitWorkbench._WORKBENCH_SESSIONS[brute_force_session.id] = brute_force_session
        end
        unsupported_req = DynamicsKitWorkbench.HTTP.Request(
            "POST",
            "/api/runs/$(brute_force_session.id)/export",
            ["Content-Type" => "application/json"],
            JSON3.write(export_payload)
        )
        unsupported_resp = DynamicsKitWorkbench._api_handler(unsupported_req)
        unsupported_body = parse_body(unsupported_resp)
        @test unsupported_resp.status == 500
        @test occursin("heatmap", unsupported_body["error"])

        export_abort_session = DynamicsKitWorkbench.WorkbenchSession(
            "workbench-export-abort",
            "bifurcation_map",
            "henon",
            "Hénon map",
            henon_map(),
            Dict{String, Any}(),
            Dict{String, Any}(),
            [1.4, 0.3],
            Dict{String, Any}(),
            Dict{String, Any}(
                "bifurcation_map" => BifurcationMapResult(
                    collect(range(1.0, 1.2; length=1200)),
                    collect(range(0.2, 0.4; length=1200)),
                    reshape(mod.(0:(1200 * 1200 - 1), 6), 1200, 1200),
                    6,
                    "Hénon map",
                    (:a, :b),
                    DynamicsKitWorkbench.Dates.now()
                )
            ),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing,
            nothing,
            nothing,
            0.0,
            0.0,
            joinpath(_paths.logs, "backend-export-abort.log"),
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )
        DynamicsKitWorkbench._clear_workbench_active_log()
        DynamicsKitWorkbench._reset_workbench_abort()
        export_abort_seen_active = false
        export_abort_requested = false
        export_abort_resp = DynamicsKitWorkbench._run_backend_heatmap_export(
            export_abort_session,
            export_payload;
            on_active=() -> begin
                export_abort_seen_active = !isempty(DynamicsKitWorkbench._get_workbench_active_log())
                export_abort_requested = DynamicsKitWorkbench._request_workbench_abort()
            end
        )
        @test export_abort_seen_active
        @test export_abort_requested
        @test export_abort_resp.status == 200
        @test any(h -> first(h) == "Content-Type" && occursin("application/json", last(h)), export_abort_resp.headers)
        export_abort_body = parse_body(export_abort_resp)
        @test export_abort_body["aborted"] == true
        @test isempty(DynamicsKitWorkbench._get_workbench_active_log())
        @test DynamicsKitWorkbench._workbench_abort_requested() == false
    end

    @testset "Lyapunov workbench sessions serialize and expose map layers" begin
        lyapunov_payload = Dict(
            "analysisType" => "lyapunov_diagram",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 1.0,
                "paramMax" => 1.02,
                "lyapunovSteps" => 3,
                "lyapunovIterations" => 24,
                "lyapunovTransient" => 16,
                "cacheSalt" => string(time_ns())
            )
        )
        lyapunov_session = DynamicsKitWorkbench._run_workbench_analysis(lyapunov_payload)
        lyapunov_plot = DynamicsKitWorkbench._session_payload(lyapunov_session)["plot"]
        @test lyapunov_plot["kind"] == "scatter"
        @test "exponent" in lyapunov_plot["availableProperties"]
        @test haskey(lyapunov_plot["pointData"], "classification")

        restored = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(lyapunov_session))
        @test restored.analysis_type == "lyapunov_diagram"
        @test restored.data["lyapunov_diagram"].params == lyapunov_session.data["lyapunov_diagram"].params

        map_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 1.0,
                "mapAMax" => 1.02,
                "mapASteps" => 2,
                "mapBMin" => 0.28,
                "mapBMax" => 0.3,
                "mapBSteps" => 2,
                "mapIterations" => 40,
                "mapMaxPeriod" => 6,
                "mapLyapunovEnabled" => true,
                "mapLyapunovIterations" => 20,
                "mapLyapunovTransient" => 12,
                "cacheSalt" => string(time_ns())
            )
        )
        map_session = DynamicsKitWorkbench._run_workbench_analysis(map_payload)
        map_plot = DynamicsKitWorkbench._session_payload(map_session)["plot"]
        @test map_plot["kind"] == "heatmap"
        @test haskey(map_plot, "lyapunovLayer")
        @test size(DynamicsKitWorkbench._matrix_from_rows(map_plot["lyapunovLayer"]["z"])) == size(map_session.data["bifurcation_map"].periodicity')
        @test map_plot["computeBackend"] == "cpu"

        field_payload = Dict(
            "analysisType" => "lyapunov_field",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 1.0,
                "mapAMax" => 1.02,
                "mapASteps" => 2,
                "mapBMin" => 0.28,
                "mapBMax" => 0.3,
                "mapBSteps" => 2,
                "mapInitialPoint" => [0.2, 0.2],
                "mapLyapunovIterations" => 20,
                "mapLyapunovTransient" => 12,
                "cacheSalt" => string(time_ns())
            )
        )
        field_session = DynamicsKitWorkbench._run_workbench_analysis(field_payload)
        field_plot = DynamicsKitWorkbench._session_payload(field_session)["plot"]
        @test field_plot["kind"] == "heatmap"
        @test haskey(field_plot, "lyapunovLayer")
        @test DynamicsKitWorkbench._matrix_from_rows(field_plot["z"]) == DynamicsKitWorkbench._matrix_from_rows(field_plot["lyapunovLayer"]["z"])
        @test field_plot["computeBackend"] == "cpu"

        restored_field = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(field_session))
        @test restored_field.analysis_type == "lyapunov_field"
        @test restored_field.data["lyapunov_field"].a_grid == field_session.data["lyapunov_field"].a_grid
        @test restored_field.data["lyapunov_field"].compute_backend == :cpu
    end

    @testset "Codim-2 and power-spectrum workbench sessions serialize" begin
        codim2_payload = Dict(
            "analysisType" => "codim2_curves",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.0,
                "mapAMax" => 1.2,
                "mapASteps" => 24,
                "mapBMin" => 0.0,
                "mapBMax" => 0.35,
                "mapBSteps" => 24,
                "mapIterations" => 50,
                "mapTransient" => 40,
                "mapMaxPeriod" => 8,
                "codim2Periods" => [1],
                "codim2Kind" => "pd",
                "cacheSalt" => string(time_ns())
            )
        )
        codim2_session = DynamicsKitWorkbench._run_workbench_analysis(codim2_payload)
        codim2_plot = DynamicsKitWorkbench._session_payload(codim2_session)["plot"]
        @test codim2_plot["kind"] == "heatmap"
        @test haskey(codim2_plot, "curveOverlays")
        @test codim2_session.analysis_type == "codim2_curves"
        restored_codim2 = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(codim2_session))
        @test restored_codim2.analysis_type == "codim2_curves"
        @test haskey(restored_codim2.data, "codim2_curves")

        spectrum_payload = Dict(
            "analysisType" => "power_spectrum",
            "systemKey" => "rossler",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.2, "b" => 0.2, "c" => 5.7),
                "bifurcationParam" => "c",
                "spectrumParamValues" => "5.7",
                "spectrumTimeStart" => 0.0,
                "spectrumTimeStop" => 10.0,
                "spectrumDt" => 0.02,
                "spectrumTailFraction" => 0.5,
                "spectrumStateIndex" => 1,
                "cacheSalt" => string(time_ns())
            )
        )
        spectrum_session = DynamicsKitWorkbench._run_workbench_analysis(spectrum_payload)
        spectrum_plot = DynamicsKitWorkbench._session_payload(spectrum_session)["plot"]
        @test spectrum_plot["kind"] == "spectrum"
        @test length(spectrum_plot["runs"]) == 1
        restored_spectrum = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(spectrum_session))
        @test restored_spectrum.analysis_type == "power_spectrum"
        @test haskey(restored_spectrum.data, "power_spectrum")
    end

    @testset "Extended analyses run, shape payloads, and round-trip" begin
        # Codim-2 defining-system engine returns a continued locus (Codim2ContinuationResult)
        # and the heatmap overlay reflects the engine; slice tracking is unaffected.
        codim2_df_payload = Dict(
            "analysisType" => "codim2_curves",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.4, "b" => 0.3),
                "mapAParam" => "a", "mapBParam" => "b",
                "mapAMin" => 0.15, "mapAMax" => 0.8, "mapASteps" => 20,
                "mapBMin" => 0.1, "mapBMax" => 0.5, "mapBSteps" => 12,
                "mapIterations" => 50, "mapTransient" => 40, "mapMaxPeriod" => 8,
                "codim2Periods" => [1], "codim2Kind" => "pd",
                "codim2Engine" => "defining_system",
                "cacheSalt" => string(time_ns()),
            ),
        )
        codim2_df = DynamicsKitWorkbench._run_workbench_analysis(codim2_df_payload)
        curves = codim2_df.data["codim2_curves"]
        @test curves[1] isa DynamicsKit.Codim2ContinuationResult
        @test curves[1].engine == :defining_system
        @test length(curves[1].primary_values) > 3
        # Locates the Hénon analytic flip a = 3(1-b)^2/4.
        @test maximum(abs.(curves[1].primary_values .- 3 .* (1 .- curves[1].secondary_values) .^ 2 ./ 4)) < 5e-3
        codim2_df_plot = DynamicsKitWorkbench._session_payload(codim2_df)["plot"]
        @test codim2_df_plot["curveOverlays"][1]["engine"] == "defining_system"
        restored_codim2_df = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(codim2_df))
        @test restored_codim2_df.data["codim2_curves"][1] isa DynamicsKit.Codim2ContinuationResult

        # Full Lyapunov spectrum at the fixed parameter point (Hénon: Σλ = log|b|).
        spectrum_payload = Dict(
            "analysisType" => "lyapunov_spectrum",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.4, "b" => 0.3),
                "lyapSpectrumK" => 0, "lyapSpectrumSteps" => 1500, "lyapSpectrumTransient" => 300,
                "cacheSalt" => string(time_ns()),
            ),
        )
        spectrum = DynamicsKitWorkbench._run_workbench_analysis(spectrum_payload)
        result = spectrum.data["lyapunov_spectrum"]
        @test result.estimation_status == :ok
        @test length(result.exponents) == 2
        @test abs(sum(result.exponents) - log(0.3)) < 0.02
        lyap_plot = DynamicsKitWorkbench._session_payload(spectrum)["plot"]
        @test lyap_plot["kind"] == "scatter"
        @test length(lyap_plot["series"]) == 3   # 2 exponents + λ = 0 reference
        restored_spectrum = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(spectrum))
        @test restored_spectrum.data["lyapunov_spectrum"].exponents == result.exponents

        # Collocation periodic-orbit continuation (continuous only).
        collocation_payload = Dict(
            "analysisType" => "collocation",
            "systemKey" => "vilnius",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.25, "b" => 30.0, "ε" => 0.2),
                "bifurcationParam" => "a", "paramMin" => 0.20, "paramMax" => 0.35,
                "ds" => 0.02, "dsmax" => 0.03, "maxSteps" => 80,
                "collocationPeriod" => 1, "collocationNtst" => 40, "collocationSettleTime" => 120.0,
                "cacheSalt" => string(time_ns()),
            ),
        )
        collocation = DynamicsKitWorkbench._run_workbench_analysis(collocation_payload)
        orbit = collocation.data["orbit_branch"]
        # Assert stable shape invariants rather than an exact orbit count (which shifts with solver /
        # tolerance / step choices): a non-empty branch with consistent, physical per-orbit arrays.
        @test orbit["count"] > 0
        @test length(orbit["params"]) == orbit["count"]
        @test length(orbit["amplitude"]) == orbit["count"]
        @test length(orbit["periods"]) == orbit["count"]
        @test all(a -> a >= 0, orbit["amplitude"])
        @test all(t -> t > 0 && isfinite(t), orbit["periods"])
        seed = orbit["connectingOrbitSeed"]
        @test seed["branchIndex"] == argmax(orbit["periods"])
        @test isapprox(seed["returnTime"], maximum(orbit["periods"]); rtol=1e-10)
        @test length(seed["t"]) == length(first(seed["states"]))
        @test length(seed["states"]) == collocation.system.dim
        colloc_plot = DynamicsKitWorkbench._session_payload(collocation)["plot"]
        @test colloc_plot["kind"] == "scatter"
        @test colloc_plot["connectingOrbitSeedAvailable"] === true
        @test Set(["param", "amplitude", "period", "stabilityCode", "pointIndex"]) ⊆ Set(keys(colloc_plot["pointData"]))
        restored_collocation = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(collocation))
        @test Int(restored_collocation.data["orbit_branch"]["count"]) == orbit["count"]
        @test restored_collocation.data["orbit_branch"]["connectingOrbitSeed"] == seed
        # Collocation is ODE-only.
        @test_throws Exception DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "collocation", "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}("analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3), "cacheSalt" => string(time_ns())),
        ))

        # Map-native fold/flip/NS special points overlaid on continuation (Hénon flip at a = 0.3675,
        # which BifurcationKit's equilibrium-convention detector misses on the map).
        cont_payload = Dict(
            "analysisType" => "continuation",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.3, "b" => 0.3),
                "bifurcationParam" => "a", "paramMin" => 0.2, "paramMax" => 0.55,
                "periods" => [1], "skeletonParams" => [0.3], "ds" => 0.005, "dsmax" => 0.02, "maxSteps" => 400,
                "detectMapSpecialPoints" => true, "threaded" => false,
                "cacheSalt" => string(time_ns()),
            ),
        )
        cont = DynamicsKitWorkbench._run_workbench_analysis(cont_payload)
        cont_specials = DynamicsKitWorkbench._session_payload(cont)["plot"]["currentSnapshot"]["specialPoints"]
        map_pd = [p for p in cont_specials if lowercase(String(get(p, "type", ""))) == "pd" && String(get(p, "source", "")) == "map"]
        @test !isempty(map_pd)
        @test any(p -> abs(Float64(p["param"]) - 0.3675) < 5e-3, map_pd)
        pd_normal_form = only(p["normalForm"] for p in map_pd if haskey(p, "normalForm"))
        @test pd_normal_form["coefficientName"] == "c"
        @test pd_normal_form["criticality"] == "supercritical"
        @test pd_normal_form["status"] == "ok"
        @test Float64(pd_normal_form["coefficient"]) > 0
        restored_cont = DynamicsKitWorkbench._deserialize_workbench_session(DynamicsKitWorkbench._serialize_workbench_session(cont))
        restored_specials = DynamicsKitWorkbench._session_payload(restored_cont)["plot"]["currentSnapshot"]["specialPoints"]
        restored_pd = only(p for p in restored_specials if lowercase(String(get(p, "type", ""))) == "pd" && String(get(p, "source", "")) == "map")
        @test restored_pd["normalForm"]["criticality"] == "supercritical"
        invalid_cont = DynamicsKitWorkbench._serialize_workbench_session(cont)
        invalid_data = Dict{String, Any}(pairs(invalid_cont["data"]))
        invalid_sets = invalid_data["map_special_points"]
        invalid_data["map_special_points"] = [
            invalid_sets[entry.id] for entry in cont.current_snapshot.branches
        ]
        invalid_cont["data"] = invalid_data
        @test_throws ErrorException DynamicsKitWorkbench._deserialize_workbench_session(
            invalid_cont)

        ns_without_multiplier = Dict{String, Any}(
            "type" => "ns", "branchId" => "branch-1", "param" => 1.0)
        ns_with_multiplier = merge(
            copy(ns_without_multiplier),
            Dict{String, Any}("criticalMultiplier" => [0.5, sqrt(3) / 2]))
        @test isnothing(DynamicsKitWorkbench._matching_special_point_index(
            [ns_without_multiplier], ns_without_multiplier))
        @test isnothing(DynamicsKitWorkbench._matching_special_point_index(
            [ns_without_multiplier], ns_with_multiplier))
        @test DynamicsKitWorkbench._matching_special_point_index(
            [ns_with_multiplier], copy(ns_with_multiplier)) == 1
        distinct_ns = merge(
            copy(ns_without_multiplier),
            Dict{String, Any}("criticalMultiplier" => [-0.5, sqrt(3) / 2]))
        @test isnothing(DynamicsKitWorkbench._matching_special_point_index(
            [ns_with_multiplier], distinct_ns))

        # Atlas uses the same existing-branch enrichment pass: it does not rerun recovery,
        # but it must expose the map-native flip marker that BifurcationKit omits.
        atlas_normal_form_payload = Dict(
            "analysisType" => "atlas",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.3, "b" => 0.3),
                "bifurcationParam" => "a", "paramMin" => 0.0, "paramMax" => 0.55,
                "periods" => [1, 2], "bfSteps" => 64, "bfIterations" => 120, "bfTransient" => 80,
                "detectMapSpecialPoints" => true, "atlasEnrichmentMode" => "eager",
                "threaded" => false, "fileCache" => false,
            ),
        )
        atlas_normal_form = DynamicsKitWorkbench._run_workbench_analysis(atlas_normal_form_payload)
        atlas_specials = DynamicsKitWorkbench._session_payload(atlas_normal_form)["plot"]["currentSnapshot"]["specialPoints"]
        atlas_pd = only(p for p in atlas_specials if lowercase(String(get(p, "type", ""))) == "pd" && String(get(p, "source", "")) == "map")
        @test abs(Float64(atlas_pd["param"]) - 0.3675) < 5e-3
        @test atlas_pd["normalForm"]["criticality"] == "supercritical"
        @test Set(keys(atlas_normal_form.data["map_special_points"])) ==
              Set(entry.id for entry in atlas_normal_form.current_snapshot.branches)
        restored_atlas = DynamicsKitWorkbench._deserialize_workbench_session(
            DynamicsKitWorkbench._serialize_workbench_session(atlas_normal_form)
        )
        @test restored_atlas.data["enrichment"]["status"] == "complete"
        @test restored_atlas.data["enrichment"]["revision"] == 1
        restored_atlas_specials = DynamicsKitWorkbench._session_payload(restored_atlas)["plot"]["currentSnapshot"]["specialPoints"]
        @test count(p -> lowercase(String(get(p, "type", ""))) == "pd" && String(get(p, "source", "")) == "map", restored_atlas_specials) == 1

        background_atlas = deepcopy(atlas_normal_form)
        background_atlas.id = "background-enrichment-$(time_ns())"
        background_atlas.run_config["atlasEnrichmentMode"] = "background"
        background_atlas.data["map_special_points"] = Dict{String, Any}()
        background_atlas.data["enrichment"] = Dict{String, Any}(
            "mode" => "background",
            "status" => "pending",
            "revision" => 0,
            "branchCount" => length(background_atlas.current_snapshot.branches),
            "completedBranchCount" => 0,
            "startedAt" => nothing,
            "completedAt" => nothing,
            "durationMs" => nothing,
            "error" => nothing,
        )
        for entry in background_atlas.current_snapshot.branches
            diagnostics = entry.metadata["diagnostics"]
            pop!(diagnostics, "numerics", nothing)
        end
        pending_roundtrip = DynamicsKitWorkbench._deserialize_workbench_session(
            DynamicsKitWorkbench._serialize_workbench_session(background_atlas)
        )
        @test pending_roundtrip.data["enrichment"]["status"] == "pending"
        @test pending_roundtrip.data["enrichment"]["revision"] == 0
        stale_running = deepcopy(background_atlas)
        stale_running.data["enrichment"]["status"] = "running"
        stale_running.data["enrichment"]["startedAt"] =
            string(DynamicsKitWorkbench.Dates.now())
        restarted_roundtrip = DynamicsKitWorkbench._deserialize_workbench_session(
            DynamicsKitWorkbench._serialize_workbench_session(stale_running)
        )
        @test restarted_roundtrip.data["enrichment"]["status"] == "pending"
        @test isnothing(restarted_roundtrip.data["enrichment"]["startedAt"])
        @test DynamicsKitWorkbench._start_atlas_enrichment!(background_atlas)
        @test !DynamicsKitWorkbench._start_atlas_enrichment!(background_atlas)
        @test timedwait(
            () -> get(background_atlas.data["enrichment"], "status", "") in
                  ("complete", "partial", "failed"),
            30.0,
        ) == :ok
        @test background_atlas.data["enrichment"]["status"] == "complete"
        @test background_atlas.data["enrichment"]["revision"] == 1
        @test all(
            haskey(entry.metadata["diagnostics"], "numerics")
            for entry in background_atlas.current_snapshot.branches
        )
        @test Set(keys(background_atlas.data["map_special_points"])) ==
              Set(entry.id for entry in background_atlas.current_snapshot.branches)
        completed_roundtrip = DynamicsKitWorkbench._deserialize_workbench_session(
            DynamicsKitWorkbench._serialize_workbench_session(background_atlas)
        )
        @test completed_roundtrip.data["enrichment"]["status"] == "complete"
        @test completed_roundtrip.data["enrichment"]["revision"] == 1

        # A failed seed is a candidate-level diagnostic, not a reason to discard every
        # successful period in a multi-period request.
        failed_outcome = DynamicsKitWorkbench._discrete_candidate_outcome(
            () -> error("synthetic PALC failure"),
            Dict{String, Any}("period" => 10, "skeletonParam" => 1.0, "seedIndex" => 1),
        )
        @test isnothing(failed_outcome.branch)
        @test failed_outcome.failure["message"] == "synthetic PALC failure"

        multi_period_payload = Dict(
            "analysisType" => "continuation",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a", "paramMin" => 0.0, "paramMax" => 1.4,
                "periods" => [1, 3, 10], "skeletonParams" => [0.6, 1.0, 1.2],
                "detectMapSpecialPoints" => false, "threaded" => false, "fileCache" => false,
            ),
        )
        multi_period = DynamicsKitWorkbench._run_workbench_analysis(multi_period_payload)
        multi_diag = multi_period.data["diagnostics"]
        @test !isempty(multi_period.current_snapshot.branches)
        @test 1 in multi_diag["resolvedPeriods"]
        @test 10 in multi_diag["resolvedPeriods"]
        @test 3 in multi_diag["unresolvedPeriods"]
        @test any(failure -> failure["period"] == 10, multi_diag["continuationFailures"])
        @test multi_diag["incomplete"] == true
        restored_multi = DynamicsKitWorkbench._deserialize_workbench_session(
            DynamicsKitWorkbench._serialize_workbench_session(multi_period)
        )
        @test restored_multi.data["diagnostics"]["unresolvedPeriods"] == multi_diag["unresolvedPeriods"]
    end

    @testset "Active progress tail is bounded and run reservation is exclusive" begin
        mktemp() do path, io
            for idx in 1:40
                println(io, "line $(idx)")
            end
            close(io)

            tail = DynamicsKitWorkbench._read_log_tail(path; max_lines=5, chunk_bytes=32)
            @test tail == ["line 36", "line 37", "line 38", "line 39", "line 40"]

            @test DynamicsKitWorkbench._begin_workbench_active_log(path)
            try
                progress = DynamicsKitWorkbench._workbench_active_progress()
                @test progress["active"] == true
                @test !haskey(progress, "logFile")
                @test progress["tail"] == DynamicsKitWorkbench._read_log_tail(path)
                @test !DynamicsKitWorkbench._begin_workbench_active_log(path * ".other")
                DynamicsKitWorkbench._clear_workbench_active_log(path * ".other")
                @test DynamicsKitWorkbench._get_workbench_active_log() == path
            finally
                DynamicsKitWorkbench._clear_workbench_active_log(path)
            end

            @test DynamicsKitWorkbench._workbench_active_progress()["active"] == false
        end
    end

    @testset "Disabling file cache avoids result-cache writes" begin
        payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0),
                "bifurcationParam" => "a",
                "paramMin" => 1.0,
                "paramMax" => 1.02,
                "bfSteps" => 3,
                "bfIterations" => 30,
                "bfTransient" => 20,
                "fileCache" => false,
                "cacheSalt" => string(time_ns())
            )
        )

        session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(payload))
        @test session.cache_hit == false
        @test isnothing(session.result_file)
        @test isnothing(DynamicsKitWorkbench._session_payload(session)["resultFile"])
        expected_cache_path = DynamicsKitWorkbench._workbench_result_path(session.cache_key, session.analysis_type, session.system_key)
        @test !isfile(expected_cache_path)

        rerun = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(payload))
        @test rerun.cache_hit == false
        @test isnothing(rerun.result_file)
        @test rerun.cache_key == session.cache_key
        @test !isfile(expected_cache_path)
    end

    @testset "Grid cache alignment helpers" begin
        coarse = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.0, x_steps=4, y_min=-1.0, y_max=1.0, y_steps=4)
        fine = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.0, x_steps=8, y_min=-1.0, y_max=1.0, y_steps=8)
        finer = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.0, x_steps=12, y_min=-1.0, y_max=1.0, y_steps=12)
        incompatible = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.0, x_steps=6, y_min=-1.0, y_max=1.0, y_steps=6)
        shifted = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.1, x_steps=8, y_min=-1.0, y_max=1.0, y_steps=8)
        rounded = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.0 + eps(), x_steps=8, y_min=-1.0, y_max=1.0 + eps(), y_steps=8)

        refine_alignment = DynamicsKitWorkbench._grid_cache_alignment(fine, coarse)
        @test !isnothing(refine_alignment)
        @test refine_alignment.x.relation == :refine
        @test refine_alignment.x.requested_to_cached == [1, 0, 2, 0, 3, 0, 4, 0, 5]
        @test refine_alignment.reusable_cells == 25

        coarsen_alignment = DynamicsKitWorkbench._grid_cache_alignment(coarse, fine)
        @test !isnothing(coarsen_alignment)
        @test coarsen_alignment.x.relation == :coarsen
        @test coarsen_alignment.x.subset_indices == [1, 3, 5, 7, 9]
        @test DynamicsKitWorkbench._grid_cache_subset_indices(4, 8) == [1, 3, 5, 7, 9]
        @test DynamicsKitWorkbench._grid_cache_can_reuse(coarse, fine)
        @test DynamicsKitWorkbench._grid_cache_can_reuse(fine, coarse)
        @test DynamicsKitWorkbench._grid_cache_can_reuse(finer, coarse)
        @test !DynamicsKitWorkbench._grid_cache_can_reuse(coarse, incompatible)
        @test isnothing(DynamicsKitWorkbench._grid_cache_alignment(coarse, shifted))
        @test !isnothing(DynamicsKitWorkbench._grid_cache_alignment(fine, rounded))

        equal_alignment = DynamicsKitWorkbench._grid_cache_alignment(coarse, coarse)
        @test !isnothing(equal_alignment)
        @test equal_alignment.x.relation == :equal
        @test isnothing(equal_alignment.x.subset_indices)
    end

    @testset "Brute-force sample cache alignment helpers" begin
        coarse = DynamicsKitWorkbench._sample_cache_line(param_min=0.0, param_max=1.0, param_steps=4)
        fine = DynamicsKitWorkbench._sample_cache_line(param_min=0.0, param_max=1.0, param_steps=8)
        finer = DynamicsKitWorkbench._sample_cache_line(param_min=0.0, param_max=1.0, param_steps=12)
        incompatible = DynamicsKitWorkbench._sample_cache_line(param_min=0.0, param_max=1.0, param_steps=6)
        shifted = DynamicsKitWorkbench._sample_cache_line(param_min=0.0, param_max=1.1, param_steps=8)

        refine_alignment = DynamicsKitWorkbench._sample_cache_alignment(fine, coarse)
        @test !isnothing(refine_alignment)
        @test refine_alignment.relation == :refine
        @test refine_alignment.requested_to_cached == [1, 0, 2, 0, 3, 0, 4, 0, 5]
        @test refine_alignment.reusable_samples == 5

        coarsen_alignment = DynamicsKitWorkbench._sample_cache_alignment(coarse, fine)
        @test !isnothing(coarsen_alignment)
        @test coarsen_alignment.relation == :coarsen
        @test coarsen_alignment.subset_indices == [1, 3, 5, 7, 9]
        @test DynamicsKitWorkbench._sample_cache_can_reuse(coarse, fine)
        @test DynamicsKitWorkbench._sample_cache_can_reuse(fine, coarse)
        @test DynamicsKitWorkbench._sample_cache_can_reuse(finer, coarse)
        @test !DynamicsKitWorkbench._sample_cache_can_reuse(coarse, incompatible)
        @test isnothing(DynamicsKitWorkbench._sample_cache_alignment(coarse, shifted))

        equal_alignment = DynamicsKitWorkbench._sample_cache_alignment(coarse, coarse)
        @test !isnothing(equal_alignment)
        @test equal_alignment.relation == :equal
        @test isnothing(equal_alignment.subset_indices)
    end

    @testset "Grid/sample cache path and selection helpers" begin
        requested_grid = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.0, x_steps=4, y_min=0.0, y_max=1.0, y_steps=4)
        fine_grid = DynamicsKitWorkbench._grid_cache_grid(x_min=0.0, x_max=1.0, x_steps=8, y_min=0.0, y_max=1.0, y_steps=8)
        requested_line = DynamicsKitWorkbench._sample_cache_line(param_min=0.0, param_max=1.0, param_steps=4)
        fine_line = DynamicsKitWorkbench._sample_cache_line(param_min=0.0, param_max=1.0, param_steps=8)

        escaped_path = DynamicsKitWorkbench._workbench_grid_cache_path("family", "bifurcation_map", "../bad:system/name\\segment", requested_grid)
        @test dirname(escaped_path) == DynamicsKitWorkbench._workbench_grid_cache_dir()
        @test !startswith(relpath(escaped_path, DynamicsKitWorkbench._workbench_grid_cache_dir()), "..")

        grid_metadata = Dict{String, Any}(
            "schema" => DynamicsKitWorkbench._WORKBENCH_GRID_CACHE_SCHEMA,
            "algorithmVersion" => DynamicsKitWorkbench._WORKBENCH_GRID_CACHE_ALGORITHM_VERSION,
            "cacheType" => "grid",
            "analysisType" => "bifurcation_map",
            "systemKey" => "tie-grid",
            "systemOptions" => Dict{String, Any}(),
            "importSource" => Dict{String, Any}(),
            "runtime" => Dict{String, String}(),
            "baseParams" => Float64[]
        )
        family_key = DynamicsKitWorkbench._grid_cache_key(grid_metadata)
        coarse_grid_path = DynamicsKitWorkbench._workbench_grid_cache_path(family_key, "bifurcation_map", "tie-grid", requested_grid)
        fine_grid_path = DynamicsKitWorkbench._workbench_grid_cache_path(family_key, "bifurcation_map", "tie-grid", fine_grid)
        DynamicsKitWorkbench._store_grid_cache(coarse_grid_path, grid_metadata, requested_grid, collect(range(0.0, 1.0, length=5)), collect(range(0.0, 1.0, length=5)), fill(1, 5, 5), trues(5, 5))
        DynamicsKitWorkbench._store_grid_cache(fine_grid_path, grid_metadata, fine_grid, collect(range(0.0, 1.0, length=9)), collect(range(0.0, 1.0, length=9)), fill(2, 9, 9), trues(9, 9))

        coarse_grid_spec = DynamicsKitWorkbench._grid_cache_spec("bifurcation_map", "tie-grid", grid_metadata, requested_grid; enabled=true)
        selected_coarse_grid = DynamicsKitWorkbench._select_grid_cache_entry(coarse_grid_spec)
        @test !isnothing(selected_coarse_grid)
        @test selected_coarse_grid["file"] == fine_grid_path

        fine_grid_spec = DynamicsKitWorkbench._grid_cache_spec("bifurcation_map", "tie-grid", grid_metadata, fine_grid; enabled=true)
        selected_fine_grid = DynamicsKitWorkbench._select_grid_cache_entry(fine_grid_spec)
        @test !isnothing(selected_fine_grid)
        @test selected_fine_grid["file"] == fine_grid_path

        sample_metadata = Dict{String, Any}(
            "schema" => DynamicsKitWorkbench._WORKBENCH_GRID_CACHE_SCHEMA,
            "algorithmVersion" => DynamicsKitWorkbench._WORKBENCH_GRID_CACHE_ALGORITHM_VERSION,
            "cacheType" => "sample",
            "analysisType" => "brute_force",
            "systemKey" => "tie-sample",
            "systemOptions" => Dict{String, Any}(),
            "importSource" => Dict{String, Any}(),
            "runtime" => Dict{String, String}(),
            "baseParams" => Float64[]
        )
        sample_family_key = DynamicsKitWorkbench._grid_cache_key(sample_metadata)
        coarse_sample_path = DynamicsKitWorkbench._workbench_sample_cache_path(sample_family_key, "brute_force", "tie-sample", requested_line)
        fine_sample_path = DynamicsKitWorkbench._workbench_sample_cache_path(sample_family_key, "brute_force", "tie-sample", fine_line)
        DynamicsKitWorkbench._store_bruteforce_sample_cache(coarse_sample_path, sample_metadata, requested_line, collect(range(0.0, 1.0, length=5)), [fill(1.0, 1, 2) for _ in 1:5], trues(5), 2)
        DynamicsKitWorkbench._store_bruteforce_sample_cache(fine_sample_path, sample_metadata, fine_line, collect(range(0.0, 1.0, length=9)), [fill(2.0, 1, 2) for _ in 1:9], trues(9), 2)

        sample_spec = DynamicsKitWorkbench._sample_cache_spec("brute_force", "tie-sample", sample_metadata, requested_line; enabled=true)
        selected_sample = DynamicsKitWorkbench._select_sample_cache_entry(sample_spec)
        @test !isnothing(selected_sample)
        @test selected_sample["file"] == fine_sample_path
    end

    @testset "Brute-force sample cache reuses exact parameter samples" begin
        base_run = Dict{String, Any}(
            "analysisParams" => Dict{String, Any}("a" => 1.2, "b" => 0.3),
            "bifurcationParam" => "a",
            "linkedBifurcationParams" => String[],
            "paramMin" => 1.0,
            "paramMax" => 1.3,
            "bfIterations" => 40,
            "bfTransient" => 20,
            "bruteForceGridCache" => true,
            "fileCache" => true
        )
        coarse_payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("bfSteps" => 4, "cacheSalt" => "bf-coarse-$(time_ns())"))
        )
        fine_payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("bfSteps" => 8, "cacheSalt" => "bf-fine-$(time_ns())"))
        )
        fresh_payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("bfSteps" => 8, "bruteForceGridCache" => false, "cacheSalt" => "bf-fresh-$(time_ns())"))
        )
        disabled_payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("bfSteps" => 8, "fileCache" => false, "cacheSalt" => "bf-disabled-$(time_ns())"))
        )
        coarsened_payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("bfSteps" => 4, "cacheSalt" => "bf-coarsen-$(time_ns())"))
        )

        coarse_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(coarse_payload))
        fine_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(fine_payload))
        fresh_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(fresh_payload))
        disabled_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(disabled_payload))
        coarsened_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(coarsened_payload))

        fine_diag = fine_session.data["diagnostics"]["gridCache"]
        disabled_diag = disabled_session.data["diagnostics"]["gridCache"]
        coarsened_diag = coarsened_session.data["diagnostics"]["gridCache"]
        targets = DynamicsKitWorkbench._matching_workbench_cache_targets(deepcopy(fine_payload))

        @test fine_session.data["brute_force"].params == fresh_session.data["brute_force"].params
        @test fine_session.data["brute_force"].points == fresh_session.data["brute_force"].points
        @test fine_diag["eligible"] == true
        @test fine_diag["hit"] == true
        @test fine_diag["reusedSamples"] == 5
        @test fine_diag["computedSamples"] == 4
        @test disabled_diag["eligible"] == false
        @test disabled_diag["disabledReason"] == "fileCache=false"
        @test coarsened_diag["eligible"] == true
        @test coarsened_diag["hit"] == true
        @test coarsened_diag["reusedSamples"] == 5
        @test coarsened_diag["computedSamples"] == 0
        @test coarse_session.data["brute_force"].params == coarsened_session.data["brute_force"].params
        @test coarse_session.data["brute_force"].points == coarsened_session.data["brute_force"].points
        @test !isempty(targets["gridFiles"])
    end

    @testset "Discrete 2D map grid cache reuses exact cells" begin
        base_run = Dict{String, Any}(
            "analysisParams" => Dict{String, Any}("a" => 0.4, "b" => 6.0),
            "mapAParam" => "u",
            "mapBParam" => "b",
            "mapAMin" => 0.85,
            "mapAMax" => 0.95,
            "mapBMin" => 5.8,
            "mapBMax" => 6.2,
            "mapMaxPeriod" => 4,
            "mapIterations" => 60,
            "mapPrecision" => 1e-4,
            "mapGridCache" => true,
            "fileCache" => true
        )
        coarse_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "ikeda",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("mapASteps" => 4, "mapBSteps" => 4, "cacheSalt" => "map-coarse-$(time_ns())"))
        )
        fine_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "ikeda",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("mapASteps" => 8, "mapBSteps" => 8, "cacheSalt" => "map-fine-$(time_ns())"))
        )
        fresh_fine_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "ikeda",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("mapASteps" => 8, "mapBSteps" => 8, "mapGridCache" => false, "cacheSalt" => "map-fresh-$(time_ns())"))
        )
        coarsened_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "ikeda",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("mapASteps" => 4, "mapBSteps" => 4, "cacheSalt" => "map-coarsen-$(time_ns())"))
        )

        coarse_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(coarse_payload))
        fine_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(fine_payload))
        fresh_fine_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(fresh_fine_payload))
        coarsened_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(coarsened_payload))

        fine_diag = fine_session.data["diagnostics"]["gridCache"]
        coarsened_diag = coarsened_session.data["diagnostics"]["gridCache"]
        fresh_status = fresh_fine_session.data["diagnostics"]["gridCache"]["status"]
        fine_status = fine_diag["status"]
        coarsened_status = coarsened_diag["status"]
        @test fine_session.data["bifurcation_map"].periodicity == fresh_fine_session.data["bifurcation_map"].periodicity
        @test fine_diag["eligible"] == true
        @test fine_diag["hit"] == true
        @test fine_diag["reusedCells"] == 25
        @test fine_diag["computedCells"] == 56
        @test fine_status["statusCodes"] == fresh_status["statusCodes"]
        @test fine_status["closureCandidatePeriods"] == fresh_status["closureCandidatePeriods"]
        @test haskey(fine_status, "closureErrors")
        @test haskey(fine_status, "closureConfidence")
        @test coarsened_diag["eligible"] == true
        @test coarsened_diag["hit"] == true
        @test coarsened_diag["reusedCells"] == 25
        @test coarsened_diag["computedCells"] == 0
        @test coarse_session.data["bifurcation_map"].periodicity == coarsened_session.data["bifurcation_map"].periodicity
        @test coarsened_status["statusCodes"] == coarse_session.data["diagnostics"]["gridCache"]["status"]["statusCodes"]
    end

    @testset "Discrete 2D map grid cache stores Lyapunov diagnostics" begin
        logistic_map = DiscreteMap(
            (x, p) -> SVector(p[1] * x[1] * (1.0 - x[1])),
            1,
            [:r, :offset],
            "Workbench logistic Lyapunov map"
        )
        cfg = BifurcationMapConfig(
            a_min=4.0, a_max=4.0, a_steps=1,
            b_min=0.0, b_max=0.0, b_steps=1,
            a_index=1,
            b_index=2,
            max_period=6,
            precision=1e-9,
            iterations=160,
            base_params=[4.0, 0.0],
            lyapunov_enabled=true,
            lyapunov_iterations=40,
            lyapunov_transient=5,
            lyapunov_neutral_tolerance=1e-2
        )
        system_key = "workbench-logistic-lyapunov-$(time_ns())"
        cache_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            logistic_map,
            system_key,
            Dict{String, Any}(),
            Dict{String, Any}(),
            cfg.base_params,
            cfg;
            run_config=Dict("fileCache" => true, "mapGridCache" => true),
            initial_point=[0.2]
        )
        first_result, first_diag = DynamicsKitWorkbench._grid_cached_bifurcation_map(logistic_map, cfg, cache_spec; initial_point=[0.2])
        second_result, second_diag = DynamicsKitWorkbench._grid_cached_bifurcation_map(logistic_map, cfg, cache_spec; initial_point=[0.2])

        @test cache_spec["familyMetadata"]["lyapunovEnabled"] == true
        @test cache_spec["familyMetadata"]["lyapunovIterations"] == 40
        @test first_result.periodicity == second_result.periodicity
        @test first_diag["lyapunov"]["statusCodes"][1, 1] == DynamicsKit._map_lyapunov_status_code(:chaotic_candidate)
        @test first_diag["lyapunov"]["exponents"][1, 1] > 0.3
        @test second_diag["hit"] == true
        @test second_diag["reusedCells"] == 4
        @test second_diag["computedCells"] == 0
        @test second_diag["lyapunov"]["exponents"] == first_diag["lyapunov"]["exponents"]

        disabled_cfg = BifurcationMapConfig(
            a_min=4.0, a_max=4.0, a_steps=1,
            b_min=0.0, b_max=0.0, b_steps=1,
            a_index=1,
            b_index=2,
            max_period=6,
            iterations=160,
            base_params=[4.0, 0.0]
        )
        disabled_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            logistic_map,
            "workbench-logistic-no-lyapunov-$(time_ns())",
            Dict{String, Any}(),
            Dict{String, Any}(),
            disabled_cfg.base_params,
            disabled_cfg;
            run_config=Dict("fileCache" => true, "mapGridCache" => true),
            initial_point=[0.2]
        )
        @test !haskey(disabled_spec["familyMetadata"], "lyapunovEnabled")
    end

    @testset "Direct Lyapunov-field grid cache stores exponent cells" begin
        logistic_map = DiscreteMap(
            (x, p) -> SVector(p[1] * x[1] * (1.0 - x[1])),
            1,
            [:r, :offset],
            "Workbench logistic direct Lyapunov field"
        )
        cfg = BifurcationMapConfig(
            a_min=4.0, a_max=4.0, a_steps=1,
            b_min=0.0, b_max=0.0, b_steps=1,
            a_index=1,
            b_index=2,
            base_params=[4.0, 0.0],
            lyapunov_enabled=true,
            lyapunov_iterations=40,
            lyapunov_transient=5,
            lyapunov_neutral_tolerance=1e-2
        )
        system_key = "workbench-logistic-direct-lyapunov-$(time_ns())"
        cache_spec = DynamicsKitWorkbench._lyapunov_field_grid_cache_spec(
            logistic_map,
            system_key,
            Dict{String, Any}(),
            Dict{String, Any}(),
            cfg.base_params,
            cfg;
            run_config=Dict("fileCache" => true, "mapGridCache" => true),
            initial_point=[0.2]
        )
        first_result, first_diag = DynamicsKitWorkbench._grid_cached_lyapunov_field(logistic_map, cfg, cache_spec; initial_point=[0.2])
        second_result, second_diag = DynamicsKitWorkbench._grid_cached_lyapunov_field(logistic_map, cfg, cache_spec; initial_point=[0.2])

        @test cache_spec["familyMetadata"]["analysisType"] == "lyapunov_field"
        @test cache_spec["familyMetadata"]["lyapunovEnabled"] == true
        @test cache_spec["familyMetadata"]["lyapunovIterations"] == 40
        @test first_result.exponents == second_result.exponents
        @test first_diag["lyapunov"]["exponents"][1, 1] > 0.3
        @test second_diag["hit"] == true
        @test second_diag["reusedCells"] == 4
        @test second_diag["computedCells"] == 0
        @test second_diag["lyapunov"]["exponents"] == first_diag["lyapunov"]["exponents"]
    end

    @testset "Continuous map cache specs fingerprint minimum crossing time" begin
        function two_param_radial_oscillator()
            function f!(du, u, p, t)
                μ = p[1]
                ω = p[2]
                r2 = u[1]^2 + u[2]^2
                du[1] = ω * u[2] + u[1] * (μ - r2)
                du[2] = -ω * u[1] + u[2] * (μ - r2)
                nothing
            end

            section = PoincareSection(
                (u, t, integrator) -> u[2];
                direction=:up,
                projection=[1],
                template=[0.0, 0.0]
            )

            ContinuousODE(
                f!, 2, section, [:μ, :ω], "Two-param radial oscillator";
                tspan_hint=8.0,
                default_initial_state=[1.0, 0.1],
                default_params=[0.25, 1.0]
            )
        end

        sys = two_param_radial_oscillator()
        base_params = copy(sys.default_params)
        solver = DynamicsKitWorkbench._workbench_solver(sys, "auto", base_params)
        run_config = Dict("fileCache" => true, "mapGridCache" => true)
        coarse_cfg = BifurcationMapConfig(
            a_min=0.22, a_max=0.28, a_steps=1,
            b_min=0.9, b_max=1.1, b_steps=1,
            a_index=1, b_index=2,
            max_period=1,
            precision=1e-4,
            iterations=12,
            base_params=base_params,
            lyapunov_enabled=true,
            lyapunov_iterations=16,
            min_crossing_time=1e-6
        )
        shifted_cfg = BifurcationMapConfig(
            a_min=0.22, a_max=0.28, a_steps=1,
            b_min=0.9, b_max=1.1, b_steps=1,
            a_index=1, b_index=2,
            max_period=1,
            precision=1e-4,
            iterations=12,
            base_params=base_params,
            lyapunov_enabled=true,
            lyapunov_iterations=16,
            min_crossing_time=1e-4
        )

        map_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            sys,
            "continuous-map-min-crossing",
            Dict{String, Any}(),
            Dict{String, Any}(),
            base_params,
            coarse_cfg;
            run_config=run_config,
            initial_point=copy(sys.default_initial_state),
            solver=solver,
            reltol=1e-6,
            abstol=1e-6
        )
        shifted_map_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            sys,
            "continuous-map-min-crossing",
            Dict{String, Any}(),
            Dict{String, Any}(),
            base_params,
            shifted_cfg;
            run_config=run_config,
            initial_point=copy(sys.default_initial_state),
            solver=solver,
            reltol=1e-6,
            abstol=1e-6
        )
        @test map_spec["familyMetadata"]["minCrossingTime"] == 1e-6
        @test shifted_map_spec["familyMetadata"]["minCrossingTime"] == 1e-4
        @test map_spec["targetFile"] != shifted_map_spec["targetFile"]

        field_spec = DynamicsKitWorkbench._lyapunov_field_grid_cache_spec(
            sys,
            "continuous-field-min-crossing",
            Dict{String, Any}(),
            Dict{String, Any}(),
            base_params,
            coarse_cfg;
            run_config=run_config,
            initial_point=copy(sys.default_initial_state),
            solver=solver,
            reltol=1e-6,
            abstol=1e-6
        )
        shifted_field_spec = DynamicsKitWorkbench._lyapunov_field_grid_cache_spec(
            sys,
            "continuous-field-min-crossing",
            Dict{String, Any}(),
            Dict{String, Any}(),
            base_params,
            shifted_cfg;
            run_config=run_config,
            initial_point=copy(sys.default_initial_state),
            solver=solver,
            reltol=1e-6,
            abstol=1e-6
        )
        @test field_spec["familyMetadata"]["minCrossingTime"] == 1e-6
        @test shifted_field_spec["familyMetadata"]["minCrossingTime"] == 1e-4
        @test field_spec["targetFile"] != shifted_field_spec["targetFile"]
    end

    @testset "Switching-event systems disable the 2D map grid cache" begin
        # Per-cell switching diagnostics are not persisted in the grid cache, so a
        # partial hit would undercount the switching summary. Such systems skip the
        # grid cache entirely; a non-switching system of the same shape still uses it.
        buck = buck_converter()
        @test !isempty(DynamicsKitWorkbench.switching_events(buck))
        cfg = BifurcationMapConfig(
            a_min=1.0, a_max=2.0, a_steps=2,
            b_min=20.0, b_max=24.0, b_steps=2,
            a_index=1, b_index=2,
            max_period=8, iterations=200,
            base_params=[1.0, 20.0]
        )
        run_config = Dict("fileCache" => true, "mapGridCache" => true)
        @test DynamicsKitWorkbench._bifurcation_map_grid_cache_disabled_reason(buck, cfg, run_config) == "switching_event_diagnostics"

        no_switch = DiscreteMap((x, p) -> SVector(p[1] * x[1] * (1.0 - x[1])), 1, [:r, :offset], "No-switch logistic")
        @test DynamicsKitWorkbench._bifurcation_map_grid_cache_disabled_reason(no_switch, cfg, run_config) === nothing
    end

    @testset "Workbench API response sanitizes non-finite map diagnostics" begin
        sys = henon_map()
        result = BifurcationMapResult(
            [0.0, 1.0],
            [0.0, 1.0],
            [1 0; 2 3],
            4,
            sys.name,
            (:a, :b),
            DynamicsKitWorkbench.Dates.now()
        )
        session = DynamicsKitWorkbench.WorkbenchSession(
            "workbench-map-json-sanitize",
            "bifurcation_map",
            "henon",
            "Hénon map",
            sys,
            Dict{String, Any}(),
            Dict{String, Any}(),
            [1.4, 0.3],
            Dict{String, Any}(),
            Dict{String, Any}(
                "bifurcation_map" => result,
                "diagnostics" => Dict{String, Any}(
                    "gridCache" => Dict{String, Any}(
                        "status" => Dict{String, Any}(
                            "statusCodes" => [1 0; 0 1],
                            "statusCounts" => Dict("0" => 2, "1" => 2),
                            "statusLabels" => Dict("0" => "chaotic", "1" => "periodic"),
                            "closureErrors" => [Inf 0.0; 1.0 2.0],
                            "closureCandidatePeriods" => [1 0; 0 1],
                            "observedPoints" => [2 0; 0 2],
                            "closureConfidence" => [1.0 0.0; 0.5 0.75],
                            "minClosureError" => 0.0,
                            "maxClosureError" => 2.0
                        )
                    )
                )
            ),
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

        response = DynamicsKitWorkbench._api_response(Dict("session" => DynamicsKitWorkbench._session_payload(session)))
        body = JSON3.read(String(Vector{UInt8}(response.body)))

        @test response.status == 200
        @test isnothing(body["session"]["diagnostics"]["gridCache"]["status"]["closureErrors"][1][1])
    end

    @testset "2D map neighbor-seed mode bypasses grid cache" begin
        multistable_map = DiscreteMap(
            (x, p) -> p[2] < 0.5 ? SVector(1.0) : (x[1] > 0.5 ? SVector(-1.0) : (x[1] < -0.5 ? SVector(1.0) : SVector(0.0))),
            1,
            [:a, :b],
            "Seed-sensitive test map"
        )
        cfg = BifurcationMapConfig(
            a_min=0.0, a_max=0.0, a_steps=0,
            b_min=0.0, b_max=1.0, b_steps=1,
            a_index=1,
            b_index=2,
            max_period=2,
            precision=1e-8,
            iterations=4,
            base_params=[0.0, 0.0],
            reuse_neighbor_seeds=true
        )
        cache_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            multistable_map,
            "seed-sensitive-test-map",
            Dict{String, Any}(),
            Dict{String, Any}(),
            cfg.base_params,
            cfg;
            run_config=Dict("fileCache" => true, "mapGridCache" => true, "mapSeedMode" => "neighbor_full")
        )

        cached_result, diagnostics = DynamicsKitWorkbench._grid_cached_bifurcation_map(multistable_map, cfg, cache_spec)
        direct_result = bifurcation_map(multistable_map, cfg)

        @test cached_result.periodicity == direct_result.periodicity
        @test vec(cached_result.periodicity) == [1, 2]
        @test diagnostics["eligible"] == false
        @test diagnostics["disabledReason"] == "mapSeedMode=neighbor_full"
        @test diagnostics["reusedCells"] == 0
        @test diagnostics["computedCells"] == 2
        @test diagnostics["neighborSeed"]["seedMode"] == "neighbor_full"
        @test isnothing(diagnostics["neighborSeed"]["neighborTransient"])
        @test isnothing(diagnostics["cacheFile"])

        accelerated_cfg = BifurcationMapConfig(
            a_min=0.0, a_max=0.0, a_steps=0,
            b_min=0.0, b_max=1.0, b_steps=1,
            a_index=1,
            b_index=2,
            max_period=2,
            precision=1e-8,
            iterations=4,
            base_params=[0.0, 0.0],
            reuse_neighbor_seeds=true,
            neighbor_transient=0
        )
        accelerated_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            multistable_map,
            "seed-sensitive-test-map",
            Dict{String, Any}(),
            Dict{String, Any}(),
            accelerated_cfg.base_params,
            accelerated_cfg;
            run_config=Dict("fileCache" => true, "mapGridCache" => true, "mapSeedMode" => "neighbor_accelerated", "mapNeighborTransient" => 0)
        )
        _, accelerated_diag = DynamicsKitWorkbench._grid_cached_bifurcation_map(multistable_map, accelerated_cfg, accelerated_spec)
        @test accelerated_diag["eligible"] == false
        @test accelerated_diag["disabledReason"] == "mapSeedMode=neighbor_accelerated"
        @test accelerated_diag["neighborSeed"]["seedMode"] == "neighbor_accelerated"
        @test accelerated_diag["neighborSeed"]["neighborTransient"] == 0
    end

    @testset "2D map multi-seed mode bypasses grid cache" begin
        multistable_map = DiscreteMap(
            (x, p) -> x[1] < 0.0 ? SVector(-1.0) : (x[1] < 1.5 ? SVector(2.0) : SVector(1.0)),
            1,
            [:a, :b],
            "Workbench two-attractor map"
        )
        cfg = BifurcationMapConfig(
            a_min=0.0, a_max=0.0, a_steps=0,
            b_min=0.0, b_max=0.0, b_steps=0,
            a_index=1,
            b_index=2,
            max_period=3,
            precision=1e-10,
            iterations=6,
            base_params=[0.0, 0.0],
            multistability_initial_points=[[-1.0]]
        )
        cache_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            multistable_map,
            "workbench-two-attractor-map",
            Dict{String, Any}(),
            Dict{String, Any}(),
            cfg.base_params,
            cfg;
            run_config=Dict("fileCache" => true, "mapGridCache" => true)
        )
        result, diagnostics = DynamicsKitWorkbench._grid_cached_bifurcation_map(multistable_map, cfg, cache_spec)

        @test result.periodicity[1, 1] == 2
        @test diagnostics["eligible"] == false
        @test diagnostics["disabledReason"] == "multistability_initial_points"
        @test diagnostics["computedCells"] == 1
        @test diagnostics["multistability"]["coexistenceCells"] == 1
        @test diagnostics["multistability"]["periodSets"][1, 1] == [1, 2]

        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            multistable_map,
            [0.0, 0.0],
            Dict{String, Any}(
                "fileCache" => true,
                "mapGridCache" => true,
                "mapAMin" => 0.0,
                "mapAMax" => 0.0,
                "mapASteps" => 0,
                "mapBMin" => 0.0,
                "mapBMax" => 0.0,
                "mapBSteps" => 0,
                "mapMaxPeriod" => 3,
                "mapIterations" => 6,
                "mapPrecision" => 1e-10,
                "mapMultiSeedInitialPoints" => [[-1.0]]
            )
        )
        @test data["diagnostics"]["multistability"]["seedCount"] == 2
        @test data["diagnostics"]["gridCache"]["disabledReason"] == "multistability_initial_points"
    end

    @testset "2D map initial-point override replaces the base seed" begin
        multistable_map = DiscreteMap(
            (x, p) -> x[1] < 0.0 ? SVector(-1.0) : (x[1] < 1.5 ? SVector(2.0) : SVector(1.0)),
            1,
            [:a, :b],
            "Workbench two-attractor map"
        )
        run_config = Dict{String, Any}(
            "fileCache" => true,
            "mapGridCache" => true,
            "mapAMin" => 0.0,
            "mapAMax" => 0.0,
            "mapASteps" => 0,
            "mapBMin" => 0.0,
            "mapBMax" => 0.0,
            "mapBSteps" => 0,
            "mapMaxPeriod" => 3,
            "mapIterations" => 6,
            "mapPrecision" => 1e-10
        )

        default_data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            multistable_map,
            "workbench-two-attractor-map-initial-override",
            Dict{String, Any}(),
            Dict{String, Any}(),
            [0.0, 0.0],
            deepcopy(run_config)
        )
        @test default_data["bifurcation_map"].periodicity[1, 1] == 2
        @test default_data["diagnostics"]["gridCache"]["eligible"] == true

        override_data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            multistable_map,
            "workbench-two-attractor-map-initial-override",
            Dict{String, Any}(),
            Dict{String, Any}(),
            [0.0, 0.0],
            merge(deepcopy(run_config), Dict{String, Any}("mapInitialPoint" => [-1.0]))
        )
        @test override_data["bifurcation_map"].periodicity[1, 1] == 1
        @test override_data["diagnostics"]["gridCache"]["eligible"] == true

        override_cfg = BifurcationMapConfig(
            a_min=0.0, a_max=0.0, a_steps=0,
            b_min=0.0, b_max=0.0, b_steps=0,
            a_index=1,
            b_index=2,
            max_period=3,
            precision=1e-10,
            iterations=6,
            base_params=[0.0, 0.0]
        )
        override_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(
            multistable_map,
            "workbench-two-attractor-map-initial-override",
            Dict{String, Any}(),
            Dict{String, Any}(),
            override_cfg.base_params,
            override_cfg;
            run_config=run_config,
            initial_point=[-1.0]
        )
        @test override_spec["familyMetadata"]["initialPoint"] == [-1.0]
    end

    @testset "Workbench initial-point override affects brute-force, continuation, and atlas" begin
        cubic_map = DiscreteMap(
            (x, p) -> SVector(p[1] * x[1] - x[1]^3),
            1,
            [:mu],
            "Workbench cubic branch map"
        )
        base_params = [1.2]
        empty_spec = Dict{String, Any}()
        mean_column(values) = sum(values) / length(values)
        branch_points(snapshot) = first(snapshot.branches).branch.branch.branch
        mean_branch_x(snapshot) = sum(getproperty(pt, :x1) for pt in branch_points(snapshot)) / length(branch_points(snapshot))

        brute_force_base = Dict{String, Any}(
            "bifurcationParam" => "mu",
            "paramMin" => 1.15,
            "paramMax" => 1.25,
            "bfSteps" => 6,
            "bfIterations" => 18,
            "bfTransient" => 6,
            "fileCache" => false
        )
        brute_force_positive, _ = DynamicsKitWorkbench._run_bruteforce_analysis(
            cubic_map,
            "workbench-cubic-map",
            Dict{String, Any}(),
            Dict{String, Any}(),
            base_params,
            merge(copy(brute_force_base), Dict{String, Any}("initialPoint" => [1.0], "cacheSalt" => "bf-pos-$(time_ns())"))
        )
        brute_force_negative, _ = DynamicsKitWorkbench._run_bruteforce_analysis(
            cubic_map,
            "workbench-cubic-map",
            Dict{String, Any}(),
            Dict{String, Any}(),
            base_params,
            merge(copy(brute_force_base), Dict{String, Any}("initialPoint" => [-1.0], "cacheSalt" => "bf-neg-$(time_ns())"))
        )
        @test mean_column(brute_force_positive["brute_force"].points[:, 1]) > 0
        @test mean_column(brute_force_negative["brute_force"].points[:, 1]) < 0

        continuation_base = Dict{String, Any}(
            "bifurcationParam" => "mu",
            "paramMin" => 1.1,
            "paramMax" => 1.3,
            "periods" => [1],
            "skeletonParams" => [1.2],
            "searchMin" => [-1.5],
            "searchMax" => [1.5],
            "nInitial" => 6,
            "tol" => 1e-10,
            "maxIter" => 50,
            "maxBranchesPerPeriod" => 1,
            "threaded" => false,
            "fileCache" => false
        )
        _, continuation_positive = DynamicsKitWorkbench._run_continuation_analysis(
            cubic_map,
            "workbench-cubic-map",
            Dict{String, Any}(),
            empty_spec,
            Dict{String, Any}(),
            base_params,
            merge(copy(continuation_base), Dict{String, Any}("initialPoint" => [1.0], "cacheSalt" => "cont-pos-$(time_ns())"))
        )
        _, continuation_negative = DynamicsKitWorkbench._run_continuation_analysis(
            cubic_map,
            "workbench-cubic-map",
            Dict{String, Any}(),
            empty_spec,
            Dict{String, Any}(),
            base_params,
            merge(copy(continuation_base), Dict{String, Any}("initialPoint" => [-1.0], "cacheSalt" => "cont-neg-$(time_ns())"))
        )
        @test mean_branch_x(continuation_positive) > 0
        @test mean_branch_x(continuation_negative) < 0

        atlas_base = Dict{String, Any}(
            "bifurcationParam" => "mu",
            "paramMin" => 1.1,
            "paramMax" => 1.3,
            "periods" => [1],
            "atlasMaxPeriod" => 1,
            "bfSteps" => 12,
            "bfIterations" => 18,
            "bfTransient" => 6,
            "atlasReconSteps" => 12,
            "searchMin" => [-1.5],
            "searchMax" => [1.5],
            "nInitial" => 6,
            "tol" => 1e-10,
            "maxIter" => 50,
            "maxBranchesPerPeriod" => 1,
            "atlasMaxTotalBranches" => 1,
            "threaded" => false,
            "fileCache" => false
        )
        atlas_positive, _ = DynamicsKitWorkbench._run_atlas_analysis(
            cubic_map,
            "workbench-cubic-map",
            Dict{String, Any}(),
            empty_spec,
            Dict{String, Any}(),
            base_params,
            merge(copy(atlas_base), Dict{String, Any}("initialPoint" => [1.0], "cacheSalt" => "atlas-pos-$(time_ns())"))
        )
        atlas_negative, _ = DynamicsKitWorkbench._run_atlas_analysis(
            cubic_map,
            "workbench-cubic-map",
            Dict{String, Any}(),
            empty_spec,
            Dict{String, Any}(),
            base_params,
            merge(copy(atlas_base), Dict{String, Any}("initialPoint" => [-1.0], "cacheSalt" => "atlas-neg-$(time_ns())"))
        )
        @test mean_column(atlas_positive["brute_force"].points[:, 1]) > 0
        @test mean_column(atlas_negative["brute_force"].points[:, 1]) < 0
    end

    @testset "Workbench 2D map tolerates blank neighbor tile sizes" begin
        payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "ikeda",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "mapAParam" => "u",
                "mapBParam" => "b",
                "mapAMin" => 0.9,
                "mapAMax" => 0.91,
                "mapASteps" => 1,
                "mapBMin" => 5.9,
                "mapBMax" => 6.0,
                "mapBSteps" => 1,
                "mapIterations" => 24,
                "mapMaxPeriod" => 4,
                "mapGridCache" => true,
                "mapSeedMode" => "neighbor_accelerated",
                "mapNeighborTransient" => 0,
                "mapNeighborTileSizeA" => nothing,
                "mapNeighborTileSizeB" => nothing,
                "fileCache" => true,
                "cacheSalt" => "map-neighbor-null-tiles-$(time_ns())"
            )
        )

        targets = DynamicsKitWorkbench._matching_workbench_cache_targets(deepcopy(payload))
        session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(payload))
        diagnostics = session.data["diagnostics"]
        grid_diag = diagnostics["gridCache"]
        neighbor_diag = diagnostics["neighborSeed"]

        @test haskey(targets, "gridFiles")
        @test grid_diag["eligible"] == false
        @test grid_diag["disabledReason"] == "mapSeedMode=neighbor_accelerated"
        @test neighbor_diag["seedMode"] == "neighbor_accelerated"
        @test neighbor_diag["neighborTransient"] == 0
        @test neighbor_diag["tileCount"] == 1
        @test neighbor_diag["tileSizeA"] == 2
        @test neighbor_diag["tileSizeB"] == 2
    end

    @testset "Workbench map seed parsing reports actionable validation errors" begin
        @test DynamicsKitWorkbench._optional_nonnegative_int("", "mapNeighborTransient") === nothing

        missing_transient_error = try
            DynamicsKitWorkbench._map_seed_settings_from_run_config(Dict{String, Any}(
                "mapSeedMode" => "neighbor_accelerated",
                "mapNeighborTransient" => ""
            ))
            nothing
        catch err
            err
        end
        @test missing_transient_error isa ErrorException
        @test sprint(showerror, missing_transient_error) == "mapSeedMode=neighbor_accelerated requires a non-negative mapNeighborTransient."

        invalid_transient_error = try
            DynamicsKitWorkbench._map_seed_settings_from_run_config(Dict{String, Any}(
                "mapSeedMode" => "neighbor_accelerated",
                "mapNeighborTransient" => -1
            ))
            nothing
        catch err
            err
        end
        @test invalid_transient_error isa ErrorException
        @test sprint(showerror, invalid_transient_error) == "mapNeighborTransient must be a non-negative integer, got -1."

        invalid_tile_error = try
            DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "bifurcation_map",
                "systemKey" => "ikeda",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "mapAParam" => "u",
                    "mapBParam" => "b",
                    "mapAMin" => 0.9,
                    "mapAMax" => 0.91,
                    "mapASteps" => 1,
                    "mapBMin" => 5.9,
                    "mapBMax" => 6.0,
                    "mapBSteps" => 1,
                    "mapIterations" => 24,
                    "mapMaxPeriod" => 4,
                    "mapSeedMode" => "neighbor_full",
                    "mapNeighborTileSizeA" => -1,
                    "fileCache" => false
                )
            ))
            nothing
        catch err
            err
        end
        @test invalid_tile_error isa ErrorException
        @test occursin("mapNeighborTileSizeA must be a non-negative integer, got -1.", sprint(showerror, invalid_tile_error))
    end

    @testset "Continuous 2D map grid cache matches fresh computation" begin
        function two_param_radial_oscillator()
            function f!(du, u, p, t)
                μ = p[1]
                ω = p[2]
                r2 = u[1]^2 + u[2]^2
                du[1] = ω * u[2] + u[1] * (μ - r2)
                du[2] = -ω * u[1] + u[2] * (μ - r2)
                nothing
            end

            section = PoincareSection(
                (u, t, integrator) -> u[2];
                direction=:up,
                projection=[1],
                template=[0.0, 0.0]
            )

            ContinuousODE(
                f!, 2, section, [:μ, :ω], "Two-param radial oscillator";
                tspan_hint=8.0,
                default_initial_state=[1.0, 0.1],
                default_params=[0.25, 1.0]
            )
        end

        sys = two_param_radial_oscillator()
        base_params = copy(sys.default_params)
        coarse_cfg = BifurcationMapConfig(
            a_min=0.22, a_max=0.28, a_steps=2,
            b_min=0.9, b_max=1.1, b_steps=2,
            a_index=1, b_index=2,
            max_period=1,
            precision=1e-3,
            iterations=8,
            base_params=copy(base_params)
        )
        fine_cfg = BifurcationMapConfig(
            a_min=0.22, a_max=0.28, a_steps=4,
            b_min=0.9, b_max=1.1, b_steps=4,
            a_index=1, b_index=2,
            max_period=1,
            precision=1e-3,
            iterations=8,
            base_params=copy(base_params)
        )
        solver = DynamicsKitWorkbench.Tsit5()
        coarse_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(sys, "two-param-radial", Dict{String, Any}(), Dict{String, Any}(), base_params, coarse_cfg; run_config=Dict("fileCache" => true, "mapGridCache" => true), initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fine_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(sys, "two-param-radial", Dict{String, Any}(), Dict{String, Any}(), base_params, fine_cfg; run_config=Dict("fileCache" => true, "mapGridCache" => true), initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fresh_spec = DynamicsKitWorkbench._bifurcation_map_grid_cache_spec(sys, "two-param-radial", Dict{String, Any}(), Dict{String, Any}(), base_params, fine_cfg; run_config=Dict("fileCache" => false, "mapGridCache" => true), initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)

        DynamicsKitWorkbench._grid_cached_bifurcation_map(sys, coarse_cfg, coarse_spec; initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fine_result, fine_diag = DynamicsKitWorkbench._grid_cached_bifurcation_map(sys, fine_cfg, fine_spec; initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fresh_result, fresh_diag = DynamicsKitWorkbench._grid_cached_bifurcation_map(sys, fine_cfg, fresh_spec; initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)

        @test fine_result.periodicity == fresh_result.periodicity
        @test fine_diag["eligible"] == true
        @test fine_diag["reusedCells"] == 9
        @test fine_diag["computedCells"] == 16
        @test fresh_diag["eligible"] == false
        @test fresh_diag["disabledReason"] == "fileCache=false"
    end

    @testset "Continuous brute-force sample cache matches fresh computation" begin
        sys = radial_oscillator()
        base_params = copy(sys.default_params)
        coarse_cfg = BruteForceConfig(
            param_min=0.22,
            param_max=0.28,
            param_steps=2,
            iterations=8,
            transient=5,
            param_index=1,
            fixed_params=copy(base_params)
        )
        fine_cfg = BruteForceConfig(
            param_min=0.22,
            param_max=0.28,
            param_steps=4,
            iterations=8,
            transient=5,
            param_index=1,
            fixed_params=copy(base_params)
        )
        solver = DynamicsKitWorkbench.Tsit5()
        coarse_spec = DynamicsKitWorkbench._brute_force_grid_cache_spec(sys, "radial-brute-force", Dict{String, Any}(), Dict{String, Any}(), base_params, coarse_cfg; run_config=Dict("fileCache" => true, "bruteForceGridCache" => true), initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fine_spec = DynamicsKitWorkbench._brute_force_grid_cache_spec(sys, "radial-brute-force", Dict{String, Any}(), Dict{String, Any}(), base_params, fine_cfg; run_config=Dict("fileCache" => true, "bruteForceGridCache" => true), initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fresh_spec = DynamicsKitWorkbench._brute_force_grid_cache_spec(sys, "radial-brute-force", Dict{String, Any}(), Dict{String, Any}(), base_params, fine_cfg; run_config=Dict("fileCache" => false, "bruteForceGridCache" => true), initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)

        DynamicsKitWorkbench._cached_brute_force_diagram(sys, coarse_cfg, coarse_spec; initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fine_result, fine_diag = DynamicsKitWorkbench._cached_brute_force_diagram(sys, fine_cfg, fine_spec; initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)
        fresh_result, fresh_diag = DynamicsKitWorkbench._cached_brute_force_diagram(sys, fine_cfg, fresh_spec; initial_point=copy(sys.default_initial_state), solver=solver, reltol=1e-6, abstol=1e-6)

        @test fine_result.params == fresh_result.params
        @test fine_result.points == fresh_result.points
        @test fine_diag["eligible"] == true
        @test fine_diag["reusedSamples"] == 3
        @test fine_diag["computedSamples"] == 2
        @test fresh_diag["eligible"] == false
        @test fresh_diag["disabledReason"] == "fileCache=false"
    end

    @testset "Basins grid cache reuses exact cells and fileCache=false disables it" begin
        base_run = Dict{String, Any}(
            "analysisParams" => Dict{String, Any}("a" => 1.2, "b" => 0.3),
            "bifurcationParam" => "a",
            "linkedBifurcationParams" => String[],
            "basinsBifParam" => 1.2,
            "gridXMin" => -0.4,
            "gridXMax" => 0.4,
            "gridYMin" => -0.4,
            "gridYMax" => 0.4,
            "basinsMaxPeriod" => 4,
            "basinsPrecision" => 1e-4,
            "bfIterations" => 40,
            "basinsGridCache" => true,
            "fileCache" => true
        )
        coarse_payload = Dict(
            "analysisType" => "basins",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("gridXSteps" => 4, "gridYSteps" => 4, "cacheSalt" => "basins-coarse-$(time_ns())"))
        )
        fine_payload = Dict(
            "analysisType" => "basins",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("gridXSteps" => 8, "gridYSteps" => 8, "cacheSalt" => "basins-fine-$(time_ns())"))
        )
        fresh_payload = Dict(
            "analysisType" => "basins",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("gridXSteps" => 8, "gridYSteps" => 8, "basinsGridCache" => false, "cacheSalt" => "basins-fresh-$(time_ns())"))
        )
        disabled_payload = Dict(
            "analysisType" => "basins",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(copy(base_run), Dict("gridXSteps" => 8, "gridYSteps" => 8, "fileCache" => false, "cacheSalt" => "basins-disabled-$(time_ns())"))
        )

        DynamicsKitWorkbench._run_workbench_analysis(deepcopy(coarse_payload))
        fine_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(fine_payload))
        fresh_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(fresh_payload))
        disabled_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(disabled_payload))

        fine_diag = fine_session.data["diagnostics"]["gridCache"]
        disabled_diag = disabled_session.data["diagnostics"]["gridCache"]
        @test fine_session.data["basins"].periodicity == fresh_session.data["basins"].periodicity
        @test fine_diag["eligible"] == true
        @test fine_diag["hit"] == true
        @test fine_diag["reusedCells"] == 25
        @test fine_diag["computedCells"] == 56
        @test disabled_diag["eligible"] == false
        @test disabled_diag["disabledReason"] == "fileCache=false"
        @test fine_session.data["basins"].compute_backend == :cpu
        @test DynamicsKitWorkbench._session_payload(fine_session)["plot"]["computeBackend"] == "cpu"
    end

    @testset "Compute backend routes through map/basins/lyapunov_field runners" begin
        # Cache-key correctness: two requests that are identical except for `computeBackend` must
        # never collide, even though DynamicsKit's own AutoBackend/CPUBackend resolution on this
        # GPU-less test session happens to compute the identical CPU answer for both.
        base_map_run_config = Dict{String, Any}(
            "analysisParams" => Dict{String, Any}("a" => 1.2, "b" => 0.3),
            "mapAParam" => "a",
            "mapBParam" => "b",
            "mapAMin" => 1.1,
            "mapAMax" => 1.3,
            "mapASteps" => 2,
            "mapBMin" => 0.2,
            "mapBMax" => 0.4,
            "mapBSteps" => 2,
            "mapMaxPeriod" => 4
        )
        key_args(backend) = (
            "bifurcation_map", "henon", Dict{String, Any}(), Dict{String, Any}(), [1.2, 0.3],
            merge(deepcopy(base_map_run_config), Dict{String, Any}("computeBackend" => backend))
        )
        cpu_key = DynamicsKitWorkbench._workbench_result_key(key_args("cpu")...)
        auto_key = DynamicsKitWorkbench._workbench_result_key(key_args("auto")...)
        cuda_key = DynamicsKitWorkbench._workbench_result_key(key_args("cuda")...)
        @test cpu_key != auto_key
        @test cpu_key != cuda_key
        @test auto_key != cuda_key
        # Same request, same key (stability).
        @test cpu_key == DynamicsKitWorkbench._workbench_result_key(key_args("cpu")...)

        # Actually running "cpu" and "auto" on this GPU-less session both honestly resolve to :cpu.
        cpu_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(deepcopy(base_map_run_config), Dict{String, Any}("computeBackend" => "cpu", "cacheSalt" => "computeBackend-cpu-$(time_ns())"))
        )
        auto_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(deepcopy(base_map_run_config), Dict{String, Any}("computeBackend" => "auto", "cacheSalt" => "computeBackend-auto-$(time_ns())"))
        )
        cpu_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(cpu_payload))
        auto_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(auto_payload))
        @test cpu_session.data["bifurcation_map"].compute_backend == :cpu
        @test auto_session.data["bifurcation_map"].compute_backend == :cpu
        @test cpu_session.cache_key != auto_session.cache_key

        # An explicit, unavailable GPU vendor must fail the run with a useful, specific error —
        # never a silent CPU fallback — for every GPU-eligible analysis this task wires.
        cuda_map_payload = deepcopy(cpu_payload)
        cuda_map_payload["runConfig"]["computeBackend"] = "cuda"
        cuda_map_payload["runConfig"]["cacheSalt"] = "computeBackend-cuda-map-$(time_ns())"
        @test_throws Exception DynamicsKitWorkbench._run_workbench_analysis(deepcopy(cuda_map_payload))

        basins_cuda_payload = Dict(
            "analysisType" => "basins",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.2, "b" => 0.3),
                "basinsBifParam" => 1.2,
                "gridXMin" => -0.4, "gridXMax" => 0.4, "gridXSteps" => 2,
                "gridYMin" => -0.4, "gridYMax" => 0.4, "gridYSteps" => 2,
                "computeBackend" => "cuda",
                "cacheSalt" => "computeBackend-cuda-basins-$(time_ns())"
            )
        )
        @test_throws Exception DynamicsKitWorkbench._run_workbench_analysis(deepcopy(basins_cuda_payload))

        lyapunov_field_cuda_payload = Dict(
            "analysisType" => "lyapunov_field",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.2, "b" => 0.3),
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 1.1, "mapAMax" => 1.3, "mapASteps" => 2,
                "mapBMin" => 0.2, "mapBMax" => 0.4, "mapBSteps" => 2,
                "mapLyapunovIterations" => 20,
                "computeBackend" => "cuda",
                "cacheSalt" => "computeBackend-cuda-lyap-$(time_ns())"
            )
        )
        @test_throws Exception DynamicsKitWorkbench._run_workbench_analysis(deepcopy(lyapunov_field_cuda_payload))

        # DynamicsKit 0.4.0 added GPU-eligible variational Lyapunov support for ContinuousODE
        # systems, so `computeBackend` now legitimately applies to continuous `lyapunov_field`
        # too (see `_workbench_compute_backend_applies("lyapunov_field", "continuous")`). An
        # explicit, unavailable GPU vendor must therefore fail the run just like the map/basins
        # cases above, never silently fall back to CPU.
        vilnius_params = vilnius_oscillator().param_names
        continuous_lyapunov_payload = Dict(
            "analysisType" => "lyapunov_field",
            "systemKey" => "vilnius",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}(String(name) => 1.0 for name in vilnius_params),
                "mapAParam" => String(vilnius_params[1]),
                "mapBParam" => String(vilnius_params[2]),
                "mapAMin" => 0.9, "mapAMax" => 1.1, "mapASteps" => 1,
                "mapBMin" => 0.9, "mapBMax" => 1.1, "mapBSteps" => 1,
                "mapLyapunovIterations" => 5,
                "mapLyapunovTransient" => 0,
                "computeBackend" => "cuda",
                "fileCache" => false
            )
        )
        @test_throws Exception DynamicsKitWorkbench._run_workbench_analysis(deepcopy(continuous_lyapunov_payload))

        # The same continuous system with "cpu" runs cleanly and honestly resolves to :cpu.
        continuous_cpu_payload = deepcopy(continuous_lyapunov_payload)
        continuous_cpu_payload["runConfig"]["computeBackend"] = "cpu"
        continuous_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(continuous_cpu_payload))
        @test continuous_session.data["lyapunov_field"].compute_backend == :cpu

        # codim2_curves shares the bifurcation_map runner internally but never offers the control;
        # a leftover explicit vendor pick must not reach (or fail) its internal map computation.
        codim2_payload = Dict(
            "analysisType" => "codim2_curves",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 1.0, "b" => 0.3),
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.0,
                "mapAMax" => 1.2,
                "mapASteps" => 24,
                "mapBMin" => 0.0,
                "mapBMax" => 0.35,
                "mapBSteps" => 24,
                "mapIterations" => 50,
                "mapTransient" => 40,
                "mapMaxPeriod" => 8,
                "codim2Periods" => [1],
                "codim2Kind" => "pd",
                "computeBackend" => "cuda",
                "fileCache" => false
            )
        )
        codim2_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(codim2_payload))
        @test codim2_session.data["bifurcation_map"].compute_backend == :cpu

        # Cache-key correctness, the other half of the contract: codim2_curves never offers
        # `computeBackend`, so a leftover explicit vendor pick must not fragment its result-cache
        # key either — two otherwise-identical requests differing only in that leftover value must
        # resolve to the same cache entry, not silently recompute an identical result twice.
        codim2_key_args(backend) = (
            "codim2_curves", "henon", Dict{String, Any}(), Dict{String, Any}(), [1.0, 0.3],
            DynamicsKitWorkbench._workbench_normalize_compute_backend(
                "codim2_curves", "discrete",
                Dict{String, Any}(codim2_payload["runConfig"]..., "computeBackend" => backend),
            ),
        )
        @test DynamicsKitWorkbench._workbench_result_key(codim2_key_args("cuda")...) ==
              DynamicsKitWorkbench._workbench_result_key(codim2_key_args("cpu")...)
        @test DynamicsKitWorkbench._workbench_result_key(codim2_key_args("auto")...) ==
              DynamicsKitWorkbench._workbench_result_key(codim2_key_args("cpu")...)

        # For ContinuousODE lyapunov_field: computeBackend is now eligible so a CUDA run produces
        # a different cache key from a CPU run — intentional, they produce different outputs.
        continuous_lyapunov_key_args(backend) = (
            "lyapunov_field", "vilnius", Dict{String, Any}(), Dict{String, Any}(), [1.0, 1.0],
            DynamicsKitWorkbench._workbench_normalize_compute_backend(
                "lyapunov_field", "continuous",
                Dict{String, Any}(continuous_lyapunov_payload["runConfig"]..., "computeBackend" => backend),
            ),
        )
        @test DynamicsKitWorkbench._workbench_result_key(continuous_lyapunov_key_args("cpu")...) ==
              DynamicsKitWorkbench._workbench_result_key(continuous_lyapunov_key_args("cpu")...)
        @test DynamicsKitWorkbench._workbench_result_key(continuous_lyapunov_key_args("cuda")...) !=
              DynamicsKitWorkbench._workbench_result_key(continuous_lyapunov_key_args("cpu")...)
    end

    @testset "Map grid cache is disabled when neighbouring seed reuse is enabled" begin
        payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "ikeda",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.4, "b" => 6.0),
                "mapAParam" => "u",
                "mapBParam" => "b",
                "mapAMin" => 0.85,
                "mapAMax" => 0.9,
                "mapASteps" => 3,
                "mapBMin" => 5.8,
                "mapBMax" => 6.0,
                "mapBSteps" => 3,
                "mapMaxPeriod" => 3,
                "mapIterations" => 30,
                "mapGridCache" => true,
                "mapSeedMode" => "neighbor_full",
                "fileCache" => true,
                "cacheSalt" => "neighbor-$(time_ns())"
            )
        )

        session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(payload))
        diag = session.data["diagnostics"]["gridCache"]
        neighbor_diag = session.data["diagnostics"]["neighborSeed"]
        targets = DynamicsKitWorkbench._matching_workbench_cache_targets(deepcopy(payload))
        @test diag["eligible"] == false
        @test diag["disabledReason"] == "mapSeedMode=neighbor_full"
        @test neighbor_diag["seedMode"] == "neighbor_full"
        @test isnothing(neighbor_diag["neighborTransient"])
        @test isempty(targets["gridFiles"])

        tiled_full_payload = deepcopy(payload)
        tiled_full_payload["runConfig"] = merge(copy(payload["runConfig"]), Dict(
            "mapNeighborTileSizeA" => 2,
            "mapNeighborTileSizeB" => 2,
            "cacheSalt" => "neighbor-full-tiled-$(time_ns())"
        ))
        tiled_full_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(tiled_full_payload))
        tiled_full_grid_diag = tiled_full_session.data["diagnostics"]["gridCache"]
        tiled_full_neighbor_diag = tiled_full_session.data["diagnostics"]["neighborSeed"]
        @test tiled_full_grid_diag["disabledReason"] == "mapSeedMode=neighbor_full"
        @test tiled_full_neighbor_diag["seedMode"] == "neighbor_full"
        @test isnothing(tiled_full_neighbor_diag["neighborTransient"])
        @test tiled_full_neighbor_diag["tileSizeA"] == 2
        @test tiled_full_neighbor_diag["tileSizeB"] == 2
        @test tiled_full_neighbor_diag["tileCount"] == 4
        @test tiled_full_neighbor_diag["serial"] == false

        accelerated_payload = deepcopy(payload)
        accelerated_payload["runConfig"] = merge(copy(payload["runConfig"]), Dict(
            "mapSeedMode" => "neighbor_accelerated",
            "mapNeighborTransient" => 0,
            "cacheSalt" => "neighbor-accelerated-$(time_ns())"
        ))
        accelerated_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(accelerated_payload))
        accelerated_grid_diag = accelerated_session.data["diagnostics"]["gridCache"]
        accelerated_neighbor_diag = accelerated_session.data["diagnostics"]["neighborSeed"]
        @test accelerated_grid_diag["disabledReason"] == "mapSeedMode=neighbor_accelerated"
        @test accelerated_neighbor_diag["seedMode"] == "neighbor_accelerated"
        @test accelerated_neighbor_diag["neighborTransient"] == 0

        tiled_payload = deepcopy(payload)
        tiled_payload["runConfig"] = merge(copy(payload["runConfig"]), Dict(
            "mapSeedMode" => "neighbor_accelerated",
            "mapNeighborTransient" => 0,
            "mapNeighborTileSizeA" => 2,
            "mapNeighborTileSizeB" => 2,
            "cacheSalt" => "neighbor-tiled-$(time_ns())"
        ))
        tiled_session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(tiled_payload))
        tiled_grid_diag = tiled_session.data["diagnostics"]["gridCache"]
        tiled_neighbor_diag = tiled_session.data["diagnostics"]["neighborSeed"]
        @test tiled_grid_diag["disabledReason"] == "mapSeedMode=neighbor_accelerated"
        @test tiled_neighbor_diag["seedMode"] == "neighbor_accelerated"
        @test tiled_neighbor_diag["neighborTransient"] == 0
        @test tiled_neighbor_diag["tileSizeA"] == 2
        @test tiled_neighbor_diag["tileSizeB"] == 2
        @test tiled_neighbor_diag["tileCount"] == 4
        @test tiled_neighbor_diag["serial"] == false
    end

    @testset "Workbench solver selection covers stiff systems by default" begin
        # Regression for a real failure: Colpitts dynamic-β (no ε parameter)
        # was getting plain Tsit5 from the previous "auto" heuristic, which
        # ground against maxiters on stiff regions. AutoTsit5(Rosenbrock23())
        # is the SciML-recommended unknown-stiffness default and handles both
        # the Vilnius (ε singular perturbation) and Colpitts (exponential BJT)
        # cases without per-system tuning.
        ode_systems = [
            radial_oscillator(),
            vilnius_oscillator(),
            colpitts_simple_oscillator(),
            colpitts_dynamic_beta_oscillator()
        ]
        # The bug was: "auto" silently returned plain Tsit5 for any continuous
        # system without an `ε ≤ 0.1` parameter (so Colpitts, which is stiff
        # under exponential conduction, got the non-stiff solver). The fix is
        # that "auto" now returns the AutoSwitch composite algorithm
        # universally. Behavioural check: the resolved solver must NOT be a
        # bare Tsit5 — that would mean we're back to the broken default.
        for sys in ode_systems
            auto = DynamicsKitWorkbench._workbench_solver(sys, "auto", Float64[])
            @test !(auto isa DynamicsKitWorkbench.Tsit5)
            @test !(auto isa DynamicsKitWorkbench.Rosenbrock23)
            # And the same call must be stable across invocations (no
            # accidental rebinding inside the function).
            @test typeof(auto) === typeof(DynamicsKitWorkbench._workbench_solver(sys, "auto", Float64[]))
        end

        # Explicit override keys still work and pin the algorithm.
        sys = colpitts_dynamic_beta_oscillator()
        @test DynamicsKitWorkbench._workbench_solver(sys, "tsit5", Float64[]) isa DynamicsKitWorkbench.Tsit5
        @test DynamicsKitWorkbench._workbench_solver(sys, "rosenbrock23", Float64[]) isa DynamicsKitWorkbench.Rosenbrock23

        # Strict: unknown keys throw rather than silently falling back to "auto",
        # so a UI typo or stale config surfaces as a clear error.
        @test_throws ArgumentError DynamicsKitWorkbench._workbench_solver(sys, "rk4", Float64[])
        @test_throws ArgumentError DynamicsKitWorkbench._workbench_solver(sys, "", Float64[])
    end

    @testset "Workbench compute-backend resolution" begin
        @test DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}()) isa CPUBackend
        @test DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}("computeBackend" => "cpu")) isa CPUBackend
        @test DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}("computeBackend" => "CPU")) isa CPUBackend
        @test DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}("computeBackend" => "")) isa CPUBackend
        @test DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}("computeBackend" => "auto")) isa AutoBackend
        @test DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}("computeBackend" => "Auto")) isa AutoBackend

        # No GPU vendor extension is loaded in this test session (`available_gpu_backends()` is
        # empty), so every vendor name — recognized or not — is rejected by the workbench's own
        # finite-string check before it ever reaches `Symbol(...)`: an unrecognized name and a
        # known-but-unavailable one must fail identically and precisely, never intern an arbitrary
        # symbol, and never silently resolve to a constructible-but-useless `GPUBackend`.
        @test_throws ArgumentError DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}("computeBackend" => "cuda"))
        @test_throws ArgumentError DynamicsKitWorkbench._workbench_compute_backend(Dict{String, Any}("computeBackend" => "not_a_real_vendor"))

        # Explicitly requesting a GPU vendor that is not loaded/available on this session must
        # raise a clear, specific error from DynamicsKit — never a silent CPU fallback. This
        # exercises DynamicsKit's own `gpu_backend`/kernel error path directly (constructed here via
        # the public `gpu_backend`, not the workbench's request-facing `_workbench_compute_backend`
        # above, which now rejects this vendor before DynamicsKit ever sees it).
        henon = henon_map()
        map_cfg = BifurcationMapConfig(
            a_min=0.0, a_max=0.0, a_steps=0,
            b_min=0.0, b_max=0.0, b_steps=0,
            a_index=1, b_index=2,
            max_period=2, precision=1e-6, iterations=6,
            base_params=[0.3, 0.0]
        )
        @test_throws ArgumentError bifurcation_map_kernel(henon, map_cfg; backend=gpu_backend(:cuda))
        basins_cfg = BasinsConfig(
            bif_param=0.3, max_period=2, precision=1e-6, iterations=6,
            x_min=-1.0, x_max=1.0, x_steps=1, y_min=-1.0, y_max=1.0, y_steps=1,
            fixed_params=[0.3, 0.0], param_index=1
        )
        @test_throws ArgumentError basins_of_attraction(henon, basins_cfg; backend=gpu_backend(:cuda))

        # Auto never errors on device unavailability — it falls back to CPU and the result's
        # `compute_backend` field honestly records what actually ran.
        map_result, _ = bifurcation_map_kernel(henon, map_cfg; backend=auto_backend())
        @test map_result.compute_backend == :cpu
        basins_result = basins_of_attraction(henon, basins_cfg; backend=auto_backend())
        @test basins_result.compute_backend == :cpu
    end

    @testset "Runtime and implementation fingerprints are included in caches" begin
        # The runtime fingerprint covers Julia + key analysis deps. Changing
        # any of those should produce a different cache key so that a behavior
        # change in BifurcationKit / DifferentialEquations / ForwardDiff doesn't
        # leave stale cached results live.
        fp = DynamicsKitWorkbench._workbench_runtime_fingerprint()
        @test haskey(fp, "julia")
        @test haskey(fp, "dynamicsKit")
        @test haskey(fp, "bifurcationKit")
        @test haskey(fp, "differentialEquations")
        @test haskey(fp, "forwardDiff")
        @test haskey(fp, "gpuBackends")
        @test fp["julia"] == string(VERSION)
        @test fp["gpuBackends"] == "none"   # no GPU vendor extension is loaded in this test session
        @test all(value isa AbstractString && !isempty(value) for value in values(fp))

        impl = DynamicsKitWorkbench._workbench_implementation_fingerprint()
        @test impl["version"] == DynamicsKitWorkbench._WORKBENCH_IMPLEMENTATION_FINGERPRINT_VERSION
        @test impl["sourceRoot"] == "src"
        @test impl["sourceTreeHash"] isa AbstractString
        @test length(impl["sourceTreeHash"]) == 40
        @test impl["fileCount"] > 0
        @test any(entry -> entry["path"] == "server/routes.jl", impl["files"])
        @test any(entry -> entry["path"] == "server/dynamicskit_api.jl", impl["files"])

        # The strict current session/payload shape gets a fresh cache namespace.
        @test DynamicsKitWorkbench._WORKBENCH_RESULT_SCHEMA_VERSION == 5

        # The same inputs must produce the same cache key (stability), and
        # changing only one input must change the key (sensitivity to runtime).
        args = (
            "brute_force",
            "henon",
            Dict{String, Any}(),
            Dict{String, Any}(),
            Float64[1.0, 0.3],
            Dict{String, Any}("paramMin" => 0.5, "paramMax" => 1.4)
        )
        key1 = DynamicsKitWorkbench._workbench_result_key(args...)
        key2 = DynamicsKitWorkbench._workbench_result_key(args...)
        @test key1 == key2

        original_impl_ref = DynamicsKitWorkbench._WORKBENCH_IMPLEMENTATION_FINGERPRINT_REF[]
        try
            DynamicsKitWorkbench._WORKBENCH_IMPLEMENTATION_FINGERPRINT_REF[] = Dict{String, Any}(
                "version" => DynamicsKitWorkbench._WORKBENCH_IMPLEMENTATION_FINGERPRINT_VERSION,
                "sourceRoot" => "src",
                "sourceTreeHash" => "changed",
                "fileCount" => 0,
                "files" => Any[]
            )
            @test DynamicsKitWorkbench._workbench_result_key(args...) != key1
        finally
            DynamicsKitWorkbench._WORKBENCH_IMPLEMENTATION_FINGERPRINT_REF[] = original_impl_ref
        end

        # A different runConfig must change the key — basic stability check.
        bumped_args = (args[1:5]..., Dict{String, Any}("paramMin" => 0.5, "paramMax" => 1.5))
        @test DynamicsKitWorkbench._workbench_result_key(bumped_args...) != key1

        # Fingerprint is memoised: repeated calls return the same Dict object
        # (=== identity), not just an equal value. Cheap to verify and locks in
        # the contract that callers can treat the result as immutable.
        @test DynamicsKitWorkbench._workbench_runtime_fingerprint() ===
              DynamicsKitWorkbench._workbench_runtime_fingerprint()
        @test DynamicsKitWorkbench._workbench_implementation_fingerprint() ===
              DynamicsKitWorkbench._workbench_implementation_fingerprint()

        sys = henon_map()
        bf_cfg = BruteForceConfig(
            param_min=1.0,
            param_max=1.1,
            param_steps=1,
            iterations=12,
            transient=6,
            param_index=1,
            fixed_params=[1.4, 0.3]
        )
        sample_spec = DynamicsKitWorkbench._brute_force_grid_cache_spec(
            sys,
            "henon",
            Dict{String, Any}(),
            Dict{String, Any}(),
            [1.4, 0.3],
            bf_cfg;
            run_config=Dict("fileCache" => true, "bruteForceGridCache" => true)
        )
        @test sample_spec["familyMetadata"]["implementation"] == impl

        skeleton_payload = DynamicsKitWorkbench._workbench_skeleton_cache_payload(
            "henon",
            Dict{String, Any}(),
            Dict{String, Any}(),
            [1.4, 0.3],
            Dict{String, Any}("bifurcationParam" => "a"),
            [1],
            1.2;
            analysis_type="skeleton",
            n_initial=4,
            tol=1e-8,
            max_iter=20
        )
        @test skeleton_payload["metadata"]["implementation"] == impl
        skeleton_override_payload = DynamicsKitWorkbench._workbench_skeleton_cache_payload(
            "henon",
            Dict{String, Any}(),
            Dict{String, Any}(),
            [1.4, 0.3],
            Dict{String, Any}("bifurcationParam" => "a", "initialPoint" => [0.25, -0.5]),
            [1],
            1.2;
            analysis_type="continuation",
            n_initial=4,
            tol=1e-8,
            max_iter=20,
            initial_point=[0.25, -0.5]
        )
        @test skeleton_override_payload["metadata"]["initialPoint"] == [0.25, -0.5]
    end


    @testset "Matching cache clear removes result and skeleton cache files" begin
        payload = Dict(
            "analysisType" => "skeleton",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}(
                    "a" => 1.0,
                    "b" => 0.301234
                ),
                "bifurcationParam" => "a",
                "paramMin" => 0.99,
                "paramMax" => 1.01,
                "periods" => [1],
                "skeletonParam" => 1.0,
                "nInitial" => 4,
                "maxIter" => 25,
                "tol" => 1e-9,
                "threaded" => false,
                "searchMin" => [-1.5, -1.5],
                "searchMax" => [1.5, 1.5],
                "fileCache" => true
            )
        )

        DynamicsKitWorkbench._clear_workbench_cache(deepcopy(payload); scope="matching")
        session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(payload))
        wait_for_cache_write(session)
        targets = DynamicsKitWorkbench._matching_workbench_cache_targets(deepcopy(payload))

        @test isfile(session.result_file)
        @test session.cache_hit == false
        @test session.analysis_type == "skeleton"
        @test length(targets["resultFiles"]) == 1
        @test isfile(only(targets["resultFiles"]))
        @test !isempty(targets["skeletonFiles"])
        @test all(isfile, targets["skeletonFiles"])

        cleared = DynamicsKitWorkbench._clear_workbench_cache(deepcopy(payload); scope="matching")
        @test cleared["removedResultCount"] >= 1
        @test cleared["removedSkeletonCount"] >= 1
        @test !isfile(only(targets["resultFiles"]))
        @test all(path -> !isfile(path), targets["skeletonFiles"])
    end

    @testset "Matching cache clear removes grid cache files" begin
        payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "ikeda",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("a" => 0.4, "b" => 6.0),
                "mapAParam" => "u",
                "mapBParam" => "b",
                "mapAMin" => 0.85,
                "mapAMax" => 0.95,
                "mapASteps" => 4,
                "mapBMin" => 5.8,
                "mapBMax" => 6.2,
                "mapBSteps" => 4,
                "mapMaxPeriod" => 4,
                "mapIterations" => 40,
                "mapGridCache" => true,
                "fileCache" => true,
                "cacheSalt" => "grid-clear-$(time_ns())"
            )
        )

        DynamicsKitWorkbench._clear_workbench_cache(deepcopy(payload); scope="matching")
        session = DynamicsKitWorkbench._run_workbench_analysis(deepcopy(payload))
        wait_for_cache_write(session)
        targets = DynamicsKitWorkbench._matching_workbench_cache_targets(deepcopy(payload))

        @test isfile(session.result_file)
        @test !isempty(targets["gridFiles"])
        @test all(isfile, targets["gridFiles"])

        cleared = DynamicsKitWorkbench._clear_workbench_cache(deepcopy(payload); scope="matching")
        @test cleared["removedGridCount"] >= 1
        @test all(path -> !isfile(path), targets["gridFiles"])
    end

    @testset "Cache stats report per-directory usage without opening artifacts" begin
        stats = DynamicsKitWorkbench._workbench_cache_stats()
        @test Set(entry["key"] for entry in stats["caches"]) ==
              Set(["results", "skeletons", "grids", "sweeps"])
        @test stats["totalFiles"] == sum(entry["fileCount"] for entry in stats["caches"])
        @test stats["totalBytes"] == sum(entry["sizeBytes"] for entry in stats["caches"])

        # Seed one artifact and confirm it is counted, then cleared.
        result_dir = DynamicsKitWorkbench._workbench_result_dir()
        mkpath(result_dir)
        seeded = joinpath(result_dir, "stats-probe.jld2")
        write(seeded, "probe")
        seeded_stats = DynamicsKitWorkbench._workbench_cache_stats()
        results_entry = only(filter(e -> e["key"] == "results", seeded_stats["caches"]))
        @test results_entry["fileCount"] >= 1
        @test results_entry["sizeBytes"] >= 5

        DynamicsKitWorkbench._clear_workbench_cache(Dict{String, Any}(); scope="all")
        cleared_stats = DynamicsKitWorkbench._workbench_cache_stats()
        @test cleared_stats["totalFiles"] == 0
        @test cleared_stats["totalBytes"] == 0
    end

    @testset "Async cache: _write_workbench_result_atomic writes and returns file size" begin
        case_dir = joinpath(_paths.root, "atomic-cache-$(rand(UInt32))")
        mkpath(case_dir)
        trivial_sys = DiscreteMap(
            (x, p) -> SVector(x[1] * p[1]),
            1, [:a, :b], "Trivial"
        )
        run_config = Dict{String, Any}(
            "mapAParam" => "a", "mapBParam" => "b",
            "mapAMin" => 0.1, "mapAMax" => 0.9, "mapASteps" => 2,
            "mapBMin" => 0.1, "mapBMax" => 0.9, "mapBSteps" => 2,
            "mapMaxPeriod" => 4, "mapIterations" => 8,
        )
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], run_config
        )
        ar_session = DynamicsKitWorkbench.WorkbenchSession(
            "async-cache-test", "bifurcation_map", "trivial", "Trivial",
            trivial_sys, Dict{String, Any}(), Dict{String, Any}(),
            [0.5, 0.3], Dict{String, Any}(), data,
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing, nothing, nothing, 1.0, 0.0, nothing, nothing, nothing, false, Dict{String, Any}()
        )
        target = joinpath(case_dir, "test_result.jld2")
        sz = DynamicsKitWorkbench._write_workbench_result_atomic(ar_session, target)
        @test isfile(target)
        @test sz > 0
        @test sz == filesize(target)
        tmp_files = filter(f -> contains(f, ".tmp."), readdir(case_dir))
        @test isempty(tmp_files)

        isolated_target = joinpath(case_dir, "isolated_result.jld2")
        ar_session.ui_state["marker"] = "before"
        frozen_payload = DynamicsKitWorkbench._workbench_result_payload(ar_session, isolated_target)
        ar_session.ui_state["marker"] = "after"
        DynamicsKitWorkbench._write_workbench_result_payload_atomic(frozen_payload, isolated_target)
        isolated = DynamicsKitWorkbench.JLD2.load(isolated_target, "session")
        @test isolated["ui_state"]["marker"] == "before"
    end

    @testset "Async cache registry: _register_cache_write and _complete_cache_write" begin
        key = "/test/fake/path_$(rand(UInt32)).jld2"
        gen = DynamicsKitWorkbench._register_cache_write(key, "sess-test-1")
        @test gen > 0
        entry = DynamicsKitWorkbench._cache_write_status(key)
        @test !isnothing(entry)
        @test entry.status == :pending
        @test entry.session_id == "sess-test-1"
        @test entry.generation == gen
        DynamicsKitWorkbench._complete_cache_write(key, gen; file_size=1024)
        entry2 = DynamicsKitWorkbench._cache_write_status(key)
        @test entry2.status == :complete
        @test entry2.file_size == 1024
        @test isnothing(entry2.error_message)
    end

    @testset "Async cache registry: failure records error message" begin
        key = "/test/fake/fail_$(rand(UInt32)).jld2"
        gen = DynamicsKitWorkbench._register_cache_write(key, "sess-fail-1")
        DynamicsKitWorkbench._complete_cache_write(key, gen; error_msg="disk full")
        entry = DynamicsKitWorkbench._cache_write_status(key)
        @test entry.status == :failed
        @test entry.error_message == "disk full"
        @test isnothing(entry.file_size)
    end

    @testset "Async cache: _wait_for_cache_write returns immediately when complete" begin
        key = "/test/fake/wait_$(rand(UInt32)).jld2"
        gen = DynamicsKitWorkbench._register_cache_write(key, "sess-wait-1")
        DynamicsKitWorkbench._complete_cache_write(key, gen; file_size=512)
        result = DynamicsKitWorkbench._wait_for_cache_write(key; timeout_s=1.0)
        @test !isnothing(result)
        @test result.status == :complete
    end

    @testset "Cache registry: stale pending entries pruned by ttl_seconds" begin
        key = "/test/fake/stale_$(rand(UInt32)).jld2"
        gen = DynamicsKitWorkbench._register_cache_write(key, "sess-stale-1")
        # Force the queued_at to be well in the past by directly inserting a backdated entry.
        lock(DynamicsKitWorkbench._CACHE_WRITE_REGISTRY_LOCK) do
            DynamicsKitWorkbench._CACHE_WRITE_REGISTRY[key] = DynamicsKitWorkbench.CacheWriteEntry(
                "sess-stale-1", gen, time() - 7200.0, nothing, :pending, nothing, nothing)
        end
        @test !isnothing(DynamicsKitWorkbench._cache_write_status(key))
        DynamicsKitWorkbench._prune_cache_write_registry(; ttl_seconds=3600.0)
        @test isnothing(DynamicsKitWorkbench._cache_write_status(key))
    end

    @testset "Cache registry: stale completed entries pruned; recent ones kept" begin
        old_key = "/test/fake/old_done_$(rand(UInt32)).jld2"
        new_key = "/test/fake/new_done_$(rand(UInt32)).jld2"
        old_gen = DynamicsKitWorkbench._register_cache_write(old_key, "sess-old")
        new_gen = DynamicsKitWorkbench._register_cache_write(new_key, "sess-new")
        lock(DynamicsKitWorkbench._CACHE_WRITE_REGISTRY_LOCK) do
            DynamicsKitWorkbench._CACHE_WRITE_REGISTRY[old_key] = DynamicsKitWorkbench.CacheWriteEntry(
                "sess-old", old_gen, time() - 7300.0, time() - 7200.0, :complete, nothing, 100)
            DynamicsKitWorkbench._CACHE_WRITE_REGISTRY[new_key] = DynamicsKitWorkbench.CacheWriteEntry(
                "sess-new", new_gen, time() - 100.0, time() - 50.0, :complete, nothing, 200)
        end
        DynamicsKitWorkbench._prune_cache_write_registry(; ttl_seconds=3600.0)
        @test isnothing(DynamicsKitWorkbench._cache_write_status(old_key))
        @test !isnothing(DynamicsKitWorkbench._cache_write_status(new_key))
    end

    @testset "Cache registry: old generation completion does not overwrite newer registration" begin
        key = "/test/fake/ownership_$(rand(UInt32)).jld2"
        gen1 = DynamicsKitWorkbench._register_cache_write(key, "sess-old-owner")
        # Simulate a newer run re-registering the same target before the old task completes.
        gen2 = DynamicsKitWorkbench._register_cache_write(key, "sess-new-owner")
        @test gen2 > gen1
        # Old task finishes and tries to mark complete with the stale generation token.
        DynamicsKitWorkbench._complete_cache_write(key, gen1; file_size=512)
        entry = DynamicsKitWorkbench._cache_write_status(key)
        # Registry must still reflect the newer registration as pending.
        @test entry.status == :pending
        @test entry.session_id == "sess-new-owner"
        @test entry.generation == gen2
        # New task completes with the correct token.
        DynamicsKitWorkbench._complete_cache_write(key, gen2; file_size=1024)
        entry2 = DynamicsKitWorkbench._cache_write_status(key)
        @test entry2.status == :complete
        @test entry2.file_size == 1024
    end

    @testset "Cache registry: _wait_for_cache_write recovers from existing file without waiting" begin
        tmp_dir = joinpath(_paths.root, "registry-file-recovery-$(rand(UInt32))")
        mkpath(tmp_dir)
        target = joinpath(tmp_dir, "already_written.jld2")
        write(target, "dummy")
        gen = DynamicsKitWorkbench._register_cache_write(target, "sess-recovery")
        # Even though registry says :pending, the file exists — must return :complete immediately.
        result = DynamicsKitWorkbench._wait_for_cache_write(target; timeout_s=1.0)
        @test !isnothing(result)
        @test result.status == :complete
        reported = DynamicsKitWorkbench._reported_cache_write_status(target)
        @test reported.status == :complete
        @test reported.generation == gen
        @test reported.file_size == filesize(target)
    end

    @testset "Cache registry: _wait_for_cache_write timeout marks entry failed without blocking newer gen" begin
        key = "/test/fake/timeout_$(rand(UInt32)).jld2"
        gen = DynamicsKitWorkbench._register_cache_write(key, "sess-timeout")
        # The key has no real writer; wait with a very short timeout.
        result = DynamicsKitWorkbench._wait_for_cache_write(key; timeout_s=0.05)
        # After timeout the entry must not remain :pending.
        @test !isnothing(result)
        @test result.status == :failed
        @test !isnothing(result.error_message) && occursin("timed out", result.error_message)
        # A new registration for the same path must not be affected by the timeout-failed entry.
        gen2 = DynamicsKitWorkbench._register_cache_write(key, "sess-retry")
        entry2 = DynamicsKitWorkbench._cache_write_status(key)
        @test entry2.status == :pending
        @test entry2.generation == gen2
        # And the timeout logic must not re-mark this newer entry failed if invoked for old gen.
        # (Verify by completing with gen2 and confirming success.)
        DynamicsKitWorkbench._complete_cache_write(key, gen2; file_size=256)
        @test DynamicsKitWorkbench._cache_write_status(key).status == :complete
    end

end
end
