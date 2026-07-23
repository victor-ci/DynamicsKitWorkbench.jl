@testset "chaos_design schema" begin
    schema = DynamicsKitWorkbench._workbench_analysis_option_schema()
    chaos_keys = Set(String[d["key"] for d in schema if "chaos_design" ∈ get(d, "appliesTo", String[])])
    @test "cdDesignParam" ∈ chaos_keys
    @test "cdDesignMin" ∈ chaos_keys
    @test "cdDesignMax" ∈ chaos_keys
    @test "cdSamplesPerAxis" ∈ chaos_keys
    @test "cdRefinementLevels" ∈ chaos_keys
    @test "cdSurvivorsPerLevel" ∈ chaos_keys
    @test "cdMaxEvaluations" ∈ chaos_keys
    @test "cdMinAmplitude" ∈ chaos_keys
    @test "cdMaxAmplitude" ∈ chaos_keys
    @test "cdMinSpectralFlatness" ∈ chaos_keys
    @test "cdMinRobustnessScore" ∈ chaos_keys
    @test "cdStateIndex" ∈ chaos_keys
    @test "cdDiscreteTransient" ∈ chaos_keys
    @test "cdDiscreteSamples" ∈ chaos_keys
    @test "cdDiscreteSampleInterval" ∈ chaos_keys
    @test "cdDiscreteWindow" ∈ chaos_keys
    @test "cdDivergenceCutoff" ∈ chaos_keys
    @test "spectrumTimeStart" ∈ chaos_keys
    @test "spectrumTimeStop" ∈ chaos_keys
    @test "spectrumDt" ∈ chaos_keys
    @test "spectrumTailFraction" ∈ chaos_keys
    @test "spectrumWindow" ∈ chaos_keys
    @test "bifurcationParam" ∈ chaos_keys
    @test "paramMin" ∈ chaos_keys
    @test "paramMax" ∈ chaos_keys
    @test "solver" ∈ chaos_keys
    @test "reltol" ∈ chaos_keys
    @test "abstol" ∈ chaos_keys
    @test "rcMinLyapunovPositiveFraction" ∈ chaos_keys
    @test "rcMinChaoticBasinFraction" ∈ chaos_keys
    @test "fileCache" ∈ chaos_keys
    @test "cacheSalt" ∈ chaos_keys
end

@testset "chaos_design analysis spec" begin
    specs = DynamicsKitWorkbench._workbench_analysis_specs()
    cd_spec = only(filter(s -> s["id"] == "chaos_design", specs))
    @test cd_spec["label"] == "Chaos source design"
    @test get(cd_spec["capabilities"], "plotKind", "") == "chaos_design"
    @test get(cd_spec, "entryPoint", "standalone") == "standalone"
end

@testset "chaos_design catalog support" begin
    specs = DynamicsKitWorkbench._workbench_builtin_system_specs()
    henon = only(filter(s -> s["id"] == "henon", specs))
    @test "chaos_design" ∈ henon["supportedAnalyses"]
    @test "cdDesignParam" ∈ keys(henon["analysisDefaults"])
    @test henon["analysisDefaults"]["cdDesignParam"] == "b"
    @test henon["analysisDefaults"]["cdDesignMin"] isa Number
    @test henon["analysisDefaults"]["cdDesignMax"] isa Number
    @test any(p["analysisType"] == "chaos_design" for p in henon["analysisPresets"])
    vilnius = only(filter(s -> s["id"] == "vilnius", specs))
    @test "chaos_design" ∈ vilnius["supportedAnalyses"]
    @test any(
        p["analysisType"] == "chaos_design" &&
        get(p["runConfig"], "cdDesignParam", "") == "ε"
        for p in vilnius["analysisPresets"]
    )
    for spec in specs
        has_basins = "basins" ∈ spec["supportedAnalyses"]
        has_cd = "chaos_design" ∈ spec["supportedAnalyses"]
        param_defaults = get(get(spec, "analysisDefaults", Dict()), "analysisParams", Dict())
        has_two_params = length(param_defaults) >= 2
        if has_cd
            @test has_basins
            @test has_two_params
        end
    end
end

@testset "chaos_design validation — param collision" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    base_params = [1.0, 0.3]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.0,
        "paramMax" => 1.4,
        "cdDesignParam" => "a",
        "cdDesignMin" => 0.1,
        "cdDesignMax" => 0.5,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 4,
    )
    @test_throws ArgumentError DynamicsKitWorkbench._run_chaos_design_analysis(sys, base_params, run_config)
end

@testset "chaos_design validation — unknown param" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    base_params = [1.0, 0.3]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.0,
        "paramMax" => 1.4,
        "cdDesignParam" => "zzz",
        "cdDesignMin" => 0.1,
        "cdDesignMax" => 0.5,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 4,
    )
    @test_throws ArgumentError DynamicsKitWorkbench._run_chaos_design_analysis(sys, base_params, run_config)
end

@testset "chaos_design validation — invalid bounds" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    base_params = [1.0, 0.3]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.4,
        "paramMax" => 1.0,
        "cdDesignParam" => "b",
        "cdDesignMin" => 0.1,
        "cdDesignMax" => 0.5,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 4,
    )
    @test_throws ArgumentError DynamicsKitWorkbench._run_chaos_design_analysis(sys, base_params, run_config)
end

@testset "chaos_design validation — search limits are not corrected" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    base_params = [1.0, 0.3]
    valid = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.0,
        "paramMax" => 1.4,
        "cdDesignParam" => "b",
        "cdDesignMin" => 0.1,
        "cdDesignMax" => 0.5,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 2,
    )
    for (key, value) in (
        ("cdSamplesPerAxis", 1),
        ("cdRefinementLevels", -1),
        ("cdSurvivorsPerLevel", 0),
        ("cdMaxEvaluations", 0),
        ("cdStateIndex", 3),
        ("cdDiscreteSamples", 3),
        ("cdDivergenceCutoff", 0.0),
    )
        config = copy(valid)
        config[key] = value
        @test_throws ArgumentError DynamicsKitWorkbench._run_chaos_design_analysis(
            sys, base_params, config)
    end
end

@testset "chaos_design validation — continuous spectrum settings" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("vilnius", Dict{String, Any}())[1]
    base_params = [0.2, 30.0, 0.2]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 0.3,
        "paramMax" => 0.4,
        "cdDesignParam" => "ε",
        "cdDesignMin" => 0.1,
        "cdDesignMax" => 0.2,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 2,
        "spectrumTimeStart" => 20.0,
        "spectrumTimeStop" => 10.0,
    )
    @test_throws ArgumentError DynamicsKitWorkbench._run_chaos_design_analysis(
        sys, base_params, run_config)
end

@testset "chaos_design cooperatively aborts between candidates" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.1,
        "paramMax" => 1.4,
        "cdDesignParam" => "b",
        "cdDesignMin" => 0.2,
        "cdDesignMax" => 0.4,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 2,
    )
    Threads.atomic_xchg!(DynamicsKitWorkbench._WORKBENCH_CANCEL, true)
    try
        @test_throws DynamicsKitWorkbench.WorkbenchAbortedError begin
            DynamicsKitWorkbench._run_chaos_design_analysis(
                sys, [1.2, 0.3], run_config)
        end
    finally
        DynamicsKitWorkbench._reset_workbench_abort()
    end
end

@testset "chaos_design dispatch — Henon fixture" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    base_params = [1.2, 0.3]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.1,
        "paramMax" => 1.4,
        "cdDesignParam" => "b",
        "cdDesignMin" => 0.2,
        "cdDesignMax" => 0.4,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 4,
        "lyapunovSteps" => 10,
        "lyapunovIterations" => 30,
        "lyapunovTransient" => 20,
        "bfSteps" => 8,
        "bfIterations" => 30,
        "bfTransient" => 20,
        "atlasMaxPeriod" => 2,
        "gridXSteps" => 6,
        "gridYSteps" => 6,
        "cdDiscreteTransient" => 50,
        "cdDiscreteSamples" => 64,
        "cdDiscreteSampleInterval" => 1,
    )
    data, _ = DynamicsKitWorkbench._run_chaos_design_analysis(sys, base_params, run_config)
    @test haskey(data, "chaos_design_result")
    result = data["chaos_design_result"]
    @test result isa ChaosDesignResult
    @test result.n_evaluated >= 1
    @test length(result.candidates) == result.n_evaluated
    @test result.operating_band == (1.1, 1.4)
    @test length(result.variables) == 1
    @test String(result.variables[1].name) == "b"
end

@testset "chaos_design payload shape" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    base_params = [1.2, 0.3]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.1,
        "paramMax" => 1.4,
        "cdDesignParam" => "b",
        "cdDesignMin" => 0.2,
        "cdDesignMax" => 0.4,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 4,
        "lyapunovSteps" => 10,
        "lyapunovIterations" => 30,
        "lyapunovTransient" => 20,
        "bfSteps" => 8,
        "bfIterations" => 30,
        "bfTransient" => 20,
        "atlasMaxPeriod" => 2,
        "gridXSteps" => 6,
        "gridYSteps" => 6,
        "cdDiscreteTransient" => 50,
        "cdDiscreteSamples" => 64,
        "cdDiscreteSampleInterval" => 1,
    )
    data, _ = DynamicsKitWorkbench._run_chaos_design_analysis(sys, base_params, run_config)
    result = data["chaos_design_result"]
    session = DynamicsKitWorkbench.WorkbenchSession(
        "test-cd-session",
        "chaos_design",
        "henon",
        "Hénon map",
        sys,
        Dict{String, Any}(),
        Dict{String, Any}(),
        base_params,
        run_config,
        data,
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
        Dict{String, Any}(),
    )
    payload = DynamicsKitWorkbench._plot_payload(session)
    @test payload["kind"] == "chaos_design"
    @test haskey(payload, "operatingBand")
    @test haskey(payload, "designParamName")
    @test payload["designParamName"] == "b"
    @test haskey(payload, "target")
    @test haskey(payload, "rankedCandidates")
    @test haskey(payload, "nEvaluated")
    @test payload["nEvaluated"] >= 1
    @test haskey(payload, "totalCandidates")
    @test payload["totalCandidates"] == length(result.ranked_candidates)
end

@testset "chaos_design save/load roundtrip" begin
    sys = DynamicsKitWorkbench._instantiate_workbench_system("henon", Dict{String, Any}())[1]
    base_params = [1.2, 0.3]
    run_config = Dict{String, Any}(
        "bifurcationParam" => "a",
        "paramMin" => 1.1,
        "paramMax" => 1.4,
        "cdDesignParam" => "b",
        "cdDesignMin" => 0.2,
        "cdDesignMax" => 0.4,
        "cdSamplesPerAxis" => 2,
        "cdRefinementLevels" => 0,
        "cdSurvivorsPerLevel" => 1,
        "cdMaxEvaluations" => 4,
        "lyapunovSteps" => 10,
        "lyapunovIterations" => 30,
        "lyapunovTransient" => 20,
        "bfSteps" => 8,
        "bfIterations" => 30,
        "bfTransient" => 20,
        "atlasMaxPeriod" => 2,
        "gridXSteps" => 6,
        "gridYSteps" => 6,
        "cdDiscreteTransient" => 50,
        "cdDiscreteSamples" => 64,
        "cdDiscreteSampleInterval" => 1,
    )
    data, _ = DynamicsKitWorkbench._run_chaos_design_analysis(sys, base_params, run_config)
    session = DynamicsKitWorkbench.WorkbenchSession(
        "test-cd-rt",
        "chaos_design",
        "henon",
        "Hénon map",
        sys,
        Dict{String, Any}(),
        Dict{String, Any}(),
        base_params,
        run_config,
        data,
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
        Dict{String, Any}(),
    )
    serialized = DynamicsKitWorkbench._serialize_session_data(session)
    restored = DynamicsKitWorkbench._deserialize_session_data("chaos_design", serialized)
    @test haskey(restored, "chaos_design_result")
    restored_result = restored["chaos_design_result"]
    @test restored_result isa ChaosDesignResult
    @test restored_result.n_evaluated == data["chaos_design_result"].n_evaluated
    @test restored_result.operating_band == data["chaos_design_result"].operating_band
    @test length(restored_result.candidates) == length(data["chaos_design_result"].candidates)
end
