with_temp_workbench_dirs() do _paths
@testset "Workbench slow preset integrations" begin
    @testset "Colpitts presets run in the workbench" begin
        continuation_payload = Dict(
            "analysisType" => "continuation",
            "systemKey" => "colpitts_dynamic_beta",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("C1" => 40e-9, "C2" => 40e-9, "V1" => 5.0, "V2" => 5.0),
                "bifurcationParam" => "C1",
                "linkedBifurcationParams" => ["C2"],
                "paramMin" => 40e-9,
                "paramMax" => 45e-9,
                "periods" => [1],
                "skeletonParams" => [42e-9],
                "skeletonParam" => 42e-9,
                "solver" => "tsit5",
                "nInitial" => 4,
                "maxBranchesPerPeriod" => 1,
                "maxIter" => 20,
                "tol" => 1e-6,
                "searchMin" => [-8.0, -8.0],
                "searchMax" => [8.0, 8.0],
                "cacheSalt" => string(time_ns())
            )
        )

        continuation_session = DynamicsKitWorkbench._run_workbench_analysis(continuation_payload)
        @test continuation_session.analysis_type == "continuation"
        @test !isnothing(continuation_session.current_snapshot)
        @test continuation_session.current_snapshot.label == "Initial continuation"
        @test continuation_session.run_config["linkedBifurcationParams"] == ["C2"]

        continuation_plot = DynamicsKitWorkbench._session_payload(continuation_session)["plot"]
        @test continuation_plot["kind"] == "overlay"
        @test isempty(continuation_plot["bruteForce"]["x"])

        brute_payload = Dict(
            "analysisType" => "brute_force",
            "systemKey" => "colpitts_dynamic_beta",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("C1" => 40e-9, "C2" => 40e-9, "V1" => 5.0, "V2" => 5.0),
                "bifurcationParam" => "C1",
                "linkedBifurcationParams" => ["C2"],
                "paramMin" => 35e-9,
                "paramMax" => 45e-9,
                "bfSteps" => 3,
                "bfIterations" => 12,
                "bfTransient" => 6,
                "solver" => "tsit5",
                "cacheSalt" => string(time_ns())
            )
        )

        brute_session = DynamicsKitWorkbench._run_workbench_analysis(brute_payload)
        brute = brute_session.data["brute_force"]
        @test brute isa BruteForceResult
        @test brute.system_name == "Colpitts (dynamic beta)"
        @test size(brute.points, 2) == 2
        @test length(brute.params) > 0

        map_payload = Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "colpitts_exponential",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => Dict{String, Any}(
                "analysisParams" => Dict{String, Any}("C1" => 40e-9, "C2" => 40e-9, "beta" => 265.0, "V1" => 5.0, "V2" => 5.0),
                "mapAParam" => "C1",
                "mapBParam" => "beta",
                "mapALinkedParams" => ["C2"],
                "mapAMin" => 35e-9,
                "mapAMax" => 45e-9,
                "mapASteps" => 2,
                "mapBMin" => 255.0,
                "mapBMax" => 265.0,
                "mapBSteps" => 2,
                "mapMaxPeriod" => 4,
                "mapPrecision" => 1e-3,
                "mapIterations" => 12,
                # Continuous maps only emit classification diagnostics when adaptive
                # refinement (their sole consumer) is enabled; turn it on so the
                # classificationStatus assertions below exercise that path.
                "mapAdaptiveRefinement" => true,
                "solver" => "tsit5",
                "cacheSalt" => string(time_ns())
            )
        )

        map_session = DynamicsKitWorkbench._run_workbench_analysis(map_payload)
        bif_map = map_session.data["bifurcation_map"]
        @test bif_map isa BifurcationMapResult
        @test bif_map.system_name == "Colpitts (exponential)"
        @test bif_map.param_names == (:C1, :beta)
        @test size(bif_map.periodicity) == (3, 3)
        map_plot = DynamicsKitWorkbench._session_payload(map_session)["plot"]
        @test map_plot["layout"]["xTitle"] == "C1=C2"
        @test map_plot["layout"]["yTitle"] == "beta"
        @test map_plot["maxPeriod"] == 4
        @test haskey(map_plot, "classificationStatus")
        @test haskey(map_plot["classificationStatus"], "statusCounts")
        @test haskey(map_plot["classificationStatus"], "statusZ")
        @test length(map_plot["classificationStatus"]["statusZ"]) == size(bif_map.periodicity, 2)
        @test length(first(map_plot["classificationStatus"]["statusZ"])) == size(bif_map.periodicity, 1)

        map_result_path = joinpath(_paths.root, "bifurcation-map-result.jld2")
        DynamicsKitWorkbench._write_workbench_result(map_session, map_result_path)
        reloaded_map_session = DynamicsKitWorkbench._load_workbench_result(map_result_path)
        reloaded_map = reloaded_map_session.data["bifurcation_map"]
        @test size(reloaded_map.periodicity) == size(bif_map.periodicity)
        @test reloaded_map.periodicity == bif_map.periodicity
        reloaded_payload = DynamicsKitWorkbench._session_payload(reloaded_map_session)["plot"]
        @test length(reloaded_payload["z"]) == size(bif_map.periodicity, 2)
        @test length(first(reloaded_payload["z"])) == size(bif_map.periodicity, 1)
        @test reloaded_payload["classificationStatus"]["statusCounts"] == map_plot["classificationStatus"]["statusCounts"]
    end

    @testset "Vilnius atlas preset runs" begin
        vilnius_spec = only(filter(spec -> spec["id"] == "vilnius", DynamicsKitWorkbench._workbench_system_specs()))
        vilnius_preset = only(filter(item -> item["id"] == "vilnius-atlas-period1-window", get(vilnius_spec, "analysisPresets", Any[])))
        @test vilnius_preset["analysisType"] == "atlas"

        preset_payload = Dict(
            "analysisType" => vilnius_preset["analysisType"],
            "systemKey" => "vilnius",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(Dict{String, Any}(vilnius_preset["runConfig"]), Dict("cacheSalt" => string(time_ns())))
        )
        preset_session = DynamicsKitWorkbench._run_workbench_analysis(preset_payload)
        @test preset_session.analysis_type == "atlas"
        @test !isnothing(preset_session.current_snapshot)
        @test preset_session.data["atlas_result"] isa AtlasResult
        @test preset_session.data["atlas_result"].system_name == "Vilnius"
        @test !isempty(preset_session.current_snapshot.branches)
    end

    @testset "Voltage-mode buck skeleton + basins presets run" begin
        spec = only(filter(s -> s["id"] == "buck_voltage_mode", DynamicsKitWorkbench._workbench_system_specs()))

        sk_preset = only(filter(item -> item["id"] == "buck_vm-skeleton-period1", get(spec, "analysisPresets", Any[])))
        sk_session = DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "skeleton",
            "systemKey" => "buck_voltage_mode",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(Dict{String, Any}(sk_preset["runConfig"]), Dict("cacheSalt" => string(time_ns()), "fileCache" => false))
        ))
        @test sk_session.analysis_type == "skeleton"
        sk_orbits = sk_session.data["skeleton"]
        @test !isempty(sk_orbits)
        @test any(get(o, "period", 0) == 1 for o in sk_orbits)

        # Basins must surface genuine multistability (coexisting attractors).
        # A coarse grid keeps the slow suite tractable; full-resolution runs live
        # in presets and benchmark/scientific-validation workflows.
        basins_preset = only(filter(item -> item["id"] == "buck_vm-basins-multistable", get(spec, "analysisPresets", Any[])))
        smaller = merge(Dict{String, Any}(basins_preset["runConfig"]),
                        Dict("gridXSteps" => 12, "gridYSteps" => 12, "bfIterations" => 1500,
                             "cacheSalt" => string(time_ns()), "fileCache" => false))
        basins_session = DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "basins",
            "systemKey" => "buck_voltage_mode",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => smaller
        ))
        @test basins_session.analysis_type == "basins"
        periods_seen = sort(unique(basins_session.data["basins"].periodicity))
        @test length(periods_seen) >= 2
    end

    @testset "Peak-current boost skeleton + 2D map presets run" begin
        spec = only(filter(s -> s["id"] == "boost_converter", DynamicsKitWorkbench._workbench_system_specs()))

        sk_preset = only(filter(item -> item["id"] == "boost-skeleton-period1", get(spec, "analysisPresets", Any[])))
        sk_session = DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "skeleton",
            "systemKey" => "boost_converter",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(Dict{String, Any}(sk_preset["runConfig"]), Dict("cacheSalt" => string(time_ns()), "fileCache" => false))
        ))
        @test sk_session.analysis_type == "skeleton"
        sk_orbits = sk_session.data["skeleton"]
        @test !isempty(sk_orbits)
        @test any(get(o, "period", 0) == 1 for o in sk_orbits)

        map_preset = only(filter(item -> item["id"] == "boost-map-iref-sc", get(spec, "analysisPresets", Any[])))
        coarse = merge(Dict{String, Any}(map_preset["runConfig"]),
                       Dict("mapASteps" => 12, "mapBSteps" => 3, "mapIterations" => 1200,
                            "cacheSalt" => string(time_ns()), "fileCache" => false))
        map_session = DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "bifurcation_map",
            "systemKey" => "boost_converter",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => coarse
        ))
        @test map_session.analysis_type == "bifurcation_map"
        map_periods = sort(unique(map_session.data["bifurcation_map"].periodicity))
        @test 1 in map_periods
        @test any(p -> p > 1, map_periods)
    end

    @testset "Memristive diode bridge skeleton + phase-portrait presets run" begin
        spec = only(filter(s -> s["id"] == "memristive_diode_bridge", DynamicsKitWorkbench._workbench_system_specs()))

        # Skeleton finds the period-1 Poincare fixed point at a = 0.014.
        sk_preset = only(filter(item -> item["id"] == "mdb-skeleton-period1", get(spec, "analysisPresets", Any[])))
        sk_session = DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "skeleton",
            "systemKey" => "memristive_diode_bridge",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(Dict{String, Any}(sk_preset["runConfig"]), Dict("cacheSalt" => string(time_ns()), "fileCache" => false))
        ))
        @test sk_session.analysis_type == "skeleton"
        sk_orbits = sk_session.data["skeleton"]
        @test !isempty(sk_orbits)
        @test any(get(o, "period", 0) == 1 for o in sk_orbits)

        pp_preset = only(filter(item -> item["id"] == "mdb-phase-chaotic", get(spec, "analysisPresets", Any[])))
        pp_session = DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "phase_portrait",
            "systemKey" => "memristive_diode_bridge",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => merge(Dict{String, Any}(pp_preset["runConfig"]), Dict("cacheSalt" => string(time_ns()), "fileCache" => false))
        ))
        @test pp_session.analysis_type == "phase_portrait"
        pp = pp_session.data["phase_portrait"]
        @test size(pp.trajectory, 1) > 100
        @test size(pp.poincare_points, 1) >= 1
        @test all(isfinite, pp.trajectory)

        basins_preset = only(filter(item -> item["id"] == "mdb-basins-multistable", get(spec, "analysisPresets", Any[])))
        coarse = merge(Dict{String, Any}(basins_preset["runConfig"]),
                       Dict("gridXSteps" => 12, "gridYSteps" => 12,
                            "cacheSalt" => string(time_ns()), "fileCache" => false))
        basins_session = DynamicsKitWorkbench._run_workbench_analysis(Dict(
            "analysisType" => "basins",
            "systemKey" => "memristive_diode_bridge",
            "systemOptions" => Dict{String, Any}(),
            "runConfig" => coarse
        ))
        @test basins_session.analysis_type == "basins"
        bres = basins_session.data["basins"]
        @test size(bres.periodicity) == (13, 13)
        @test 1 in bres.periodicity
        @test any(p -> p > 1, bres.periodicity)
    end
end
end
