# Relocated from the analysis library's `test_basins_map_refine.jl`: the workbench analysis runner
# (`_run_bifurcation_map_analysis`) is exercised here, against the workbench package, rather than in
# the library suite where it no longer belongs.
@testset "Workbench analysis runner" begin
    @testset "Atlas recon calibration mode parser normalizes inputs" begin
        @test DynamicsKitWorkbench._atlas_recon_calibration_from_run_config(Dict{String, Any}()) == :fixed
        @test DynamicsKitWorkbench._atlas_recon_calibration_from_run_config(Dict{String, Any}("atlasReconCalibration" => " Auto ")) == :auto
        @test DynamicsKitWorkbench._atlas_recon_calibration_from_run_config(Dict{String, Any}("atlasReconCalibration" => :AUTO)) == :auto
        @test_throws ErrorException DynamicsKitWorkbench._atlas_recon_calibration_from_run_config(
            Dict{String, Any}("atlasReconCalibration" => "adaptive")
        )
    end

    @testset "Bifurcation map runner coerces optional controls" begin
        stable_sys = DiscreteMap(
            (x, p) -> SVector(p[1] + p[2]),
            1, [:a, :b], "Constant 2P"
        )
        workbench_data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            stable_sys,
            [0.1, 0.3],
            Dict{String, Any}(
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.1,
                "mapAMax" => 0.2,
                "mapASteps" => 1,
                "mapBMin" => 0.3,
                "mapBMax" => 0.4,
                "mapBSteps" => 1,
                "mapMaxPeriod" => 2,
                "mapIterations" => 6,
                "mapDivergenceBailout" => true,
                "mapAmplitudeCutoff" => "not-a-number"
            )
        )
        @test workbench_data["bifurcation_map"] isa BifurcationMapResult
    end

    @testset "Bifurcation map runner threads computeBackend" begin
        stable_sys = DiscreteMap(
            (x, p) -> SVector(p[1] + p[2]),
            1, [:a, :b], "Constant 2P"
        )
        base_run_config = Dict{String, Any}(
            "mapAParam" => "a",
            "mapBParam" => "b",
            "mapAMin" => 0.1,
            "mapAMax" => 0.2,
            "mapASteps" => 1,
            "mapBMin" => 0.3,
            "mapBMax" => 0.4,
            "mapBSteps" => 1,
            "mapMaxPeriod" => 2,
            "mapIterations" => 6
        )
        default_data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(stable_sys, [0.1, 0.3], deepcopy(base_run_config))
        @test default_data["bifurcation_map"].compute_backend == :cpu

        cpu_data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            stable_sys, [0.1, 0.3], merge(deepcopy(base_run_config), Dict{String, Any}("computeBackend" => "cpu"))
        )
        @test cpu_data["bifurcation_map"].compute_backend == :cpu

        auto_data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            stable_sys, [0.1, 0.3], merge(deepcopy(base_run_config), Dict{String, Any}("computeBackend" => "auto"))
        )
        @test auto_data["bifurcation_map"].compute_backend == :cpu   # honest CPU fallback: no GPU vendor is loaded here

        # An explicit, unavailable vendor must raise — this constant map is fixed-seed with no
        # switching/multistability/linked params, so it is otherwise GPU-eligible; the failure is
        # purely about vendor availability, exercising the same path a real GPU machine would hit
        # for a genuinely ineligible configuration.
        @test_throws ArgumentError DynamicsKitWorkbench._run_bifurcation_map_analysis(
            stable_sys, [0.1, 0.3], merge(deepcopy(base_run_config), Dict{String, Any}("computeBackend" => "cuda"))
        )
    end

    @testset "Basins runner threads computeBackend" begin
        stable_sys = henon_map()
        run_config = Dict{String, Any}(
            "basinsBifParam" => 1.4,
            "gridXMin" => -1.0, "gridXMax" => 1.0, "gridXSteps" => 1,
            "gridYMin" => -1.0, "gridYMax" => 1.0, "gridYSteps" => 1,
            "basinsMaxPeriod" => 2
        )
        default_data, _ = DynamicsKitWorkbench._run_basins_analysis(stable_sys, [1.4, 0.3], deepcopy(run_config))
        @test default_data["basins"].compute_backend == :cpu

        auto_data, _ = DynamicsKitWorkbench._run_basins_analysis(
            stable_sys, [1.4, 0.3], merge(deepcopy(run_config), Dict{String, Any}("computeBackend" => "auto"))
        )
        @test auto_data["basins"].compute_backend == :cpu

        @test_throws ArgumentError DynamicsKitWorkbench._run_basins_analysis(
            stable_sys, [1.4, 0.3], merge(deepcopy(run_config), Dict{String, Any}("computeBackend" => "amdgpu"))
        )
    end

    @testset "Filippov grazing report for guarded flows" begin
        function f!(du, u, p, t)
            omega = p[2]
            du[1] = u[2]
            du[2] = -(omega^2) * u[1]
            nothing
        end
        section = PoincareSection(
            (u, t, integrator) -> u[2];
            direction=:up,
            projection=[1],
            template=[1.0, 0.0],
            constant_normal=[0.0, 1.0],
        )
        event = SwitchingEvent("impact-stop", (x, p) -> x[1] - p[1]; kind=:grazing)
        sys = ContinuousODE(
            f!, 2, section, [:stop, :omega], "Harmonic impact";
            default_initial_state=[1.0, 0.0],
            default_params=[-1.0, 1.0],
            switching_events=[event],
        )
        data, snapshot = DynamicsKitWorkbench._run_filippov_grazing_analysis(
            sys,
            [-1.0, 1.0],
            Dict{String, Any}(
                "filippovTimeStop" => 2pi,
                "filippovSampleCount" => 401,
                "filippovGuardTolerance" => 1e-7,
                "filippovVelocityTolerance" => 1e-7,
                "filippovAccelerationTolerance" => 1e-7,
                "solver" => "tsit5",
            )
        )
        @test isnothing(snapshot)
        @test data["filippov_grazing"].status === :grazing
        @test length(data["filippov_grazing"].points) == 1
        @test isapprox(only(data["filippov_grazing"].points).time, pi; atol=1e-5)
        @test data["diagnostics"]["filippov"]["pointCount"] == 1
        @test_throws ErrorException DynamicsKitWorkbench._run_filippov_grazing_analysis(
            sys,
            [-1.0, 1.0],
            Dict{String, Any}(
                "filippovTimeStart" => 2.0,
                "filippovTimeStop" => 1.0,
            )
        )
        @test_throws ErrorException DynamicsKitWorkbench._run_filippov_grazing_analysis(
            sys,
            [-1.0, 1.0],
            Dict{String, Any}(
                "filippovTimeStop" => 2.0,
                "filippovSampleCount" => 4,
            )
        )

        session = DynamicsKitWorkbench.WorkbenchSession(
            "filippov-test", "filippov_grazing", "analytic", sys.name, sys,
            Dict{String, Any}(), Dict{String, Any}(), [-1.0, 1.0],
            Dict{String, Any}("analysisParams" => Dict("stop" => -1.0, "omega" => 1.0)),
            data, DynamicsKitWorkbench.WorkbenchSnapshot[], nothing, nothing, nothing,
            0.0, 0.0, nothing, nothing, nothing, false, Dict{String, Any}(),
        )
        plot = DynamicsKitWorkbench._plot_payload(session)
        @test plot["kind"] == "filippov"
        @test plot["mode"] == "points"
        @test plot["grazing"]["status"] == "grazing"

        locus_data, _ = DynamicsKitWorkbench._run_filippov_grazing_analysis(
            sys,
            [-1.0, 1.0],
            Dict{String, Any}(
                "filippovMode" => "locus",
                "filippovTimeStop" => 5.0,
                "filippovSampleCount" => 401,
                "filippovPrimaryParam" => "stop",
                "filippovPrimaryMin" => -1.1,
                "filippovPrimaryMax" => -0.9,
                "filippovSecondaryParam" => "omega",
                "filippovSecondaryMin" => 0.9,
                "filippovSecondaryMax" => 1.1,
                "filippovSecondarySteps" => 2,
                "filippovGuardTolerance" => 1e-6,
                "filippovVelocityTolerance" => 1e-6,
            )
        )
        @test all(status -> status === :grazing, locus_data["filippov_locus"].statuses)
        @test maximum(abs.(locus_data["filippov_locus"].primary_values .+ 1.0)) <= 1e-5
        session.data = locus_data
        plot_locus = DynamicsKitWorkbench._plot_payload(session)
        @test plot_locus["kind"] == "filippov"
        @test plot_locus["mode"] == "locus"
        @test plot_locus["locus"]["statuses"] == ["grazing", "grazing", "grazing"]
    end

    @testset "Homoclinic schema and payload" begin
        schema = DynamicsKitWorkbench._workbench_analysis_option_schema()
        for key in ("bifurcationParam", "paramMin", "paramMax", "reltol", "abstol")
            descriptor = only(filter(item -> item["key"] == key, schema))
            @test "homoclinic" in descriptor["appliesTo"]
        end
        @test any(item -> item["key"] == "homoclinicProjectorRefresh", schema)
        @test any(item -> item["key"] == "homoclinicTestInclinationFlip", schema)
        homoclinic_spec = only(filter(
            item -> item["id"] == "homoclinic",
            DynamicsKitWorkbench._workbench_analysis_specs(),
        ))
        @test homoclinic_spec["capabilities"]["hasBranchInspector"] === true
        @test homoclinic_spec["capabilities"]["producesBranches"] === false
        for key in ("homoclinicEpsilonStart", "homoclinicEpsilonEnd")
            descriptor = only(filter(item -> item["key"] == key, schema))
            @test isnothing(descriptor["default"])
            @test descriptor["type"] == "optional_positive_number"
        end

        branch_wire = Dict{String, Any}(
            "format" => "homoclinic-branch-v1",
            "primaryValues" => [-0.001, -0.0015, -0.002],
            "secondaryValues" => [0.95, 1.0, 1.05],
            "returnTimes" => [15.0, 18.0, 22.0],
            "epsilonStartValues" => [0.08, 0.08, 0.08],
            "epsilonEndValues" => [0.08, 0.08, 0.08],
            "saddles" => [[0.1, 0.12, 0.15], [0.0, 0.0, 0.0]],
            "targetSaddles" => [[0.1, 0.12, 0.15], [0.0, 0.0, 0.0]],
            "testFunctions" => Dict{String, Any}(
                "nns" => [-0.1, 0.0, 0.1],
                "ifs" => ["nan", "nan", "nan"],
            ),
            "testStatuses" => Dict{String, Any}(
                "nns" => ["available", "available", "available"],
                "ifs" => ["unavailable", "unavailable", "degenerate"],
            ),
            "specialPoints" => [
                Dict("kind" => "nns", "label" => "Neutral saddle", "branchIndex" => 2,
                     "primaryParam" => -0.0015, "secondaryParam" => 1.0,
                     "testValue" => 0.001, "status" => "available", "quality" => 0.9),
                Dict("kind" => "ofu", "label" => "Unstable orbit flip", "branchIndex" => 3,
                     "primaryParam" => -0.002, "secondaryParam" => 1.05,
                     "testValue" => -0.002, "status" => "unavailable", "quality" => 0.5),
            ],
            "orbits" => [],
            "residuals" => [1e-10, 2e-10, 3e-10],
            "correctorPaths" => ["newton", "fallback", "newton"],
            "connectionKind" => "homoclinic",
            "sourcePeriod" => 8,
            "sourceIndex" => 3,
            "sourcePrimaryValue" => -0.0008,
            "baseParams" => [-0.001, 1.0, 0.4],
            "primaryParamIndex" => 1,
            "secondaryParamIndex" => 2,
            "systemName" => "Test system",
            "paramNames" => ["c", "q"],
            "diagnostics" => Dict{String, Any}(),
            "timestamp" => "2026-07-01T00:00:00",
        )

        function make_hom_session(data)
            function saddle_loop!(du, u, p, t)
                c, q, damping = p
                x, y = u
                h = y^2 / 2 - q * x^2 / 2 + x^4 / 4
                hx = -q * x + x^3
                hy = y
                du[1] = hy - damping * (h - c) * hx
                du[2] = -hx - damping * (h - c) * hy
            end
            section = PoincareSection(
                (u, t, integrator) -> u[2];
                direction=:down, projection=[1], template=[1.0, 0.0],
            )
            sys = ContinuousODE(saddle_loop!, 2, section, [:c, :q, :damping], "Test";
                default_params=[-0.001, 1.0, 0.4])
            DynamicsKitWorkbench.WorkbenchSession(
                "hom-test", "homoclinic", "analytic", sys.name, sys,
                Dict{String, Any}(), Dict{String, Any}(),
                [-0.001, 1.0, 0.4], Dict{String, Any}("analysisParams" => Dict("c" => -0.001, "q" => 1.0, "damping" => 0.4)),
                data,
                DynamicsKitWorkbench.WorkbenchSnapshot[],
                nothing, nothing, nothing, 0.0, 0.0, nothing, nothing, nothing, false, Dict{String, Any}(),
            )
        end

        session = make_hom_session(Dict("homoclinic_branch" => branch_wire))
        plot = DynamicsKitWorkbench._homoclinic_plot_payload(session)
        @test plot["kind"] == "scatter"
        @test plot["connectionKind"] == "homoclinic"
        @test plot["series"][1]["markerRole"] == "accent"
        @test plot["series"][2]["markerRole"] == "critical"
        @test !haskey(plot["series"][1], "markerColor")
        @test length(plot["pointData"]["primary"]) == 3
        @test length(plot["pointData"]["targetSaddleNorm"]) == 3
        @test length(plot["pointData"]["residual"]) == 3
        @test length(plot["pointData"]["correctorPathCode"]) == 3
        @test isapprox(plot["pointData"]["saddleNorm"][1], 0.1)
        @test isapprox(plot["pointData"]["targetSaddleNorm"][1], 0.1)
        @test isapprox(plot["pointData"]["residual"][1], 1e-10)
        @test isapprox(plot["pointData"]["residual"][2], 2e-10)
        @test plot["pointData"]["correctorPathCode"][1] == 1.0
        @test plot["pointData"]["correctorPathCode"][2] == 2.0
        @test plot["pointData"]["correctorPathCode"][3] == 1.0
        avail = Set(plot["availableProperties"])
        @test "targetSaddleNorm" in avail
        @test "residual" in avail
        @test "correctorPathCode" in avail
        @test length(plot["specialPoints"]) == 2
        @test plot["specialPoints"][1]["status"] == "available"
        @test plot["specialPoints"][2]["status"] == "unavailable"
        @test plot["testFunctions"]["nns"] == [-0.1, 0.0, 0.1]
        @test plot["testStatuses"]["nns"] == ["available", "available", "available"]
        @test plot["testStatuses"]["ifs"] == ["unavailable", "unavailable", "degenerate"]
        for (kind, expected_name) in [
            ("heteroclinic", "Heteroclinic locus"),
            ("saddle_cycle", "Saddle-cycle homoclinic locus"),
            ("homoclinic", "Homoclinic locus"),
        ]
            branch_copy = deepcopy(branch_wire)
            branch_copy["connectionKind"] = kind
            sess_copy = make_hom_session(Dict("homoclinic_branch" => branch_copy))
            p_copy = DynamicsKitWorkbench._homoclinic_plot_payload(sess_copy)
            @test p_copy["series"][1]["name"] == expected_name
        end

        session.data["source_session_id"] = "collocation-source"
        wire_from_session = DynamicsKitWorkbench._serialize_session_data(session)
        @test haskey(wire_from_session, "homoclinic_branch")
        @test wire_from_session["source_session_id"] == "collocation-source"
        restored_data = DynamicsKitWorkbench._deserialize_session_data(
            "homoclinic", wire_from_session)
        @test restored_data["source_session_id"] == "collocation-source"
        empty_wire = deepcopy(branch_wire)
        empty_wire["saddles"] = Any[]
        empty_wire["targetSaddles"] = Any[]
        empty_wire["residuals"] = Any[]
        empty_wire["correctorPaths"] = Any[]
        sess_empty = make_hom_session(Dict("homoclinic_branch" => empty_wire))
        p_empty = DynamicsKitWorkbench._homoclinic_plot_payload(sess_empty)
        @test all(iszero, p_empty["pointData"]["saddleNorm"])
        @test all(iszero, p_empty["pointData"]["targetSaddleNorm"])
        @test all(isnan, p_empty["pointData"]["residual"])
        @test all(iszero, p_empty["pointData"]["correctorPathCode"])
    end

    @testset "Homoclinic runner dispatch" begin
            function saddle_loop!(du, u, p, t)
                c, q, damping = p
                x, y = u
                h = y^2 / 2 - q * x^2 / 2 + x^4 / 4
                hx = -q * x + x^3
                hy = y
                du[1] = hy - damping * (h - c) * hx
                du[2] = -hx - damping * (h - c) * hy
                return nothing
            end
            section = PoincareSection(
                (u, t, integrator) -> u[2];
                direction=:down,
                projection=[1],
                template=[1.0, 0.0],
            )
            system = ContinuousODE(
                saddle_loop!,
                2,
                section,
                [:c, :q, :damping],
                "Analytic saddle-loop workbench fixture";
                tspan_hint=20.0,
                default_initial_state=[sqrt(1 + sqrt(1 - 0.008)), 0.0],
                default_params=[-0.002, 1.0, 0.4],
            )
            config = Dict{String, Any}(
                "analysisParams" => Dict("c" => -0.002, "q" => 1.0, "damping" => 0.4),
                "bifurcationParam" => "c",
                "paramMin" => -0.002,
                "paramMax" => -0.0002,
                "ds" => 0.0001,
                "dsmax" => 0.0002,
                "dsmin" => 1e-9,
                "maxSteps" => 40,
                "newtonTol" => 1e-10,
                "collocationPeriod" => 1,
                "collocationNtst" => 80,
                "collocationDegree" => 4,
                "collocationMeshAdapt" => true,
                "collocationSettleTime" => 0.0,
                "collocationSeedSpan" => 1.2,
                "collocationBothside" => false,
                "homoclinicParam" => "q",
                "homoclinicMin" => 0.9,
                "homoclinicMax" => 1.1,
                "homoclinicDs" => 0.005,
                "homoclinicDsmax" => 0.02,
                "homoclinicDsmin" => 1e-7,
                "homoclinicMaxSteps" => 12,
                "homoclinicNewtonTol" => 1e-5,
                "homoclinicNewtonMaxIter" => 50,
                "homoclinicMaxReturnTime" => 200.0,
                "homoclinicDetectEvents" => false,
                "homoclinicOrbitStride" => 2,
                "homoclinicMaxSavedOrbits" => 10,
                "homoclinicBothside" => false,
                "initialPoint" => [sqrt(1 + sqrt(1 - 0.008)), 0.0],
                "solver" => "tsit5",
                "reltol" => 1e-10,
                "abstol" => 1e-10,
            )
            seed_t = collect(range(0.0, 16.0, length=321))
            seed_states = reduce(hcat, (
                let τ = t - 8.0
                    [sqrt(2) * sech(τ), -sqrt(2) * sech(τ) * tanh(τ)]
                end
                for t in seed_t
            ))
            source_id = "collocation-source"
            source_data = Dict{String, Any}(
                "orbit_branch" => Dict{String, Any}(
                    "connectingOrbitSeed" => Dict{String, Any}(
                        "branchIndex" => 7,
                        "primaryParamIndex" => 1,
                        "primaryParam" => 0.0,
                        "orbitPeriod" => 1,
                        "returnTime" => 16.0,
                        "t" => seed_t,
                        "states" => [collect(Float64, row) for row in eachrow(seed_states)],
                    ),
                ),
            )
            source_session = DynamicsKitWorkbench.WorkbenchSession(
                source_id, "collocation", "analytic", system.name, system,
                Dict{String, Any}(), Dict{String, Any}(),
                [-0.002, 1.0, 0.4], deepcopy(config), source_data,
                DynamicsKitWorkbench.WorkbenchSnapshot[],
                nothing, nothing, nothing, 0.0, 0.0, nothing, nothing, nothing,
                false, Dict{String, Any}(),
            )
            config["homoclinicSourceSessionId"] = source_id
            source = DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.0, 0.4],
                config;
                sessions_override=Dict{String, Any}(source_id => source_session),
            )
            reopened_source = deepcopy(source_session)
            reopened_source.id = "collocation-source-reopened"
            reopened_config = deepcopy(config)
            reopened_config["homoclinicSourceSessionId"] = reopened_source.id
            reopened = DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.0, 0.4],
                reopened_config;
                sessions_override=Dict{String, Any}(
                    reopened_source.id => reopened_source),
            )
            @test reopened.evidence_key == source.evidence_key
            sources = DynamicsKitWorkbench._resolve_workbench_analysis_sources(
                "homoclinic",
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.0, 0.4],
                config;
                sessions_override=Dict{String, Any}(source_id => source_session),
            )
            @test sources.run_config["sourceEvidenceKey"] == source.evidence_key
            @test !haskey(sources.key_config, "homoclinicSourceSessionId")
            data, _ = DynamicsKitWorkbench._run_homoclinic_analysis(
                system, [-0.002, 1.0, 0.4], config, source)
            @test data["homoclinic_branch"]["format"] == "homoclinic-branch-v1"
            @test data["homoclinic_branch"]["connectionKind"] == "homoclinic"
            @test data["homoclinic_branch"]["sourceIndex"] == 7
            @test data["source_session_id"] == source_id
            @test haskey(data["homoclinic_branch"], "residuals")
            @test haskey(data["homoclinic_branch"], "correctorPaths")
            @test haskey(data["homoclinic_branch"], "targetSaddles")
            @test maximum(data["homoclinic_branch"]["residuals"]) < 1e-5

            missing_seed = deepcopy(source_session)
            missing_seed.data = Dict("orbit_branch" => Dict{String, Any}())
            @test_throws ArgumentError DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.0, 0.4],
                config;
                sessions_override=Dict{String, Any}(source_id => missing_seed),
            )
            @test_throws ArgumentError DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.003, 1.0, 0.4],
                config;
                sessions_override=Dict{String, Any}(source_id => source_session),
            )

            cycle_config = deepcopy(config)
            cycle_config["homoclinicConnectionKind"] = "cycle_connection"
            @test_throws ArgumentError DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.2, 0.4],
                cycle_config;
                sessions_override=Dict{String, Any}(source_id => source_session),
            )

            target_session = deepcopy(source_session)
            target_session.id = "collocation-target"
            target_session.base_params = [-0.002, 1.2, 0.4]
            target_session.run_config = deepcopy(config)
            target_session.run_config["analysisParams"] = Dict("c" => -0.002, "q" => 1.2, "damping" => 0.4)
            cycle_config["homoclinicTargetSessionId"] = target_session.id
            resolved_cycle = DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.2, 0.4],
                cycle_config;
                sessions_override=Dict{String, Any}(
                    source_id => source_session,
                    target_session.id => target_session,
                ),
            )
            @test resolved_cycle.connection_kind === :cycle_connection
            @test resolved_cycle.target_session_id == target_session.id

            bad_target = deepcopy(target_session)
            bad_seed = deepcopy(bad_target.data["orbit_branch"]["connectingOrbitSeed"])
            bad_seed["primaryParamIndex"] = 2
            bad_target.data = Dict("orbit_branch" => Dict("connectingOrbitSeed" => bad_seed))
            @test_throws ArgumentError DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.2, 0.4],
                cycle_config;
                sessions_override=Dict{String, Any}(
                    source_id => source_session,
                    target_session.id => bad_target,
                ),
            )

            far_target = deepcopy(target_session)
            far_seed = deepcopy(far_target.data["orbit_branch"]["connectingOrbitSeed"])
            far_seed["primaryParam"] = 0.01
            far_target.data = Dict("orbit_branch" => Dict("connectingOrbitSeed" => far_seed))
            @test_throws ArgumentError DynamicsKitWorkbench._resolve_homoclinic_source(
                system,
                "analytic",
                Dict{String, Any}(),
                Dict{String, Any}(),
                [-0.002, 1.2, 0.4],
                cycle_config;
                sessions_override=Dict{String, Any}(
                    source_id => source_session,
                    target_session.id => far_target,
                ),
            )
    end

    @testset "Codim-2 organising points" begin
            henon = DynamicsKit.DiscreteMap(
                (x, p) -> SVector(1.0 - p[1]*x[1]^2 + x[2], p[2]*x[1]),
                2, [:a, :b], "Hénon (organising points)"
            )
            base_params = [0.4, 0.3]

            codim2_payload = Dict{String, Any}(
                "analysisType" => "codim2_curves",
                "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "analysisParams" => Dict{String, Any}("a" => 0.4, "b" => 0.3),
                    "mapAParam" => "a", "mapBParam" => "b",
                    "mapAMin" => 0.05, "mapAMax" => 1.0,
                    "mapASteps" => 20, "mapBMin" => 0.1, "mapBMax" => 0.5,
                    "mapBSteps" => 12, "mapIterations" => 60, "mapTransient" => 50,
                    "mapMaxPeriod" => 8,
                    "codim2Periods" => [1, 2], "codim2Kind" => "pd",
                    "codim2Engine" => "defining_system",
                    "cacheSalt" => string(time_ns()),
                ),
            )
            session = DynamicsKitWorkbench._run_workbench_analysis(codim2_payload)

            @testset "Runner stores aligned special-points array" begin
                @test haskey(session.data, "codim2_special_points")
                sps = session.data["codim2_special_points"]
                @test sps isa AbstractVector
                # One entry per curve, aligned with codim2_curves.
                @test length(sps) == length(session.data["codim2_curves"])
                # Count may be zero when the test range has no test-function sign-change;
                # the diagnostics field must match exactly (verifies pipeline ran end-to-end).
                total = sum(length(v) for v in sps)
                @test session.data["diagnostics"]["specialPointCount"] == total
                # Every point must be a Codim2SpecialPoint with valid coordinates.
                for pts in sps
                    for pt in pts
                        @test pt isa DynamicsKit.Codim2SpecialPoint
                        @test pt.status in (:sampled, :interpolated, :unavailable)
                        @test isfinite(pt.primary_param)
                        @test isfinite(pt.secondary_param)
                end
            end

            @testset "Payload exposes codim2SpecialPoints at plot top level" begin
                plot_payload = DynamicsKitWorkbench._session_payload(session)["plot"]
                @test plot_payload["kind"] == "heatmap"
                @test haskey(plot_payload, "codim2SpecialPoints")
                pts_payload = plot_payload["codim2SpecialPoints"]
                @test pts_payload isa AbstractVector
                if !isempty(pts_payload)
                    pt = first(pts_payload)
                    # Required wire keys
                    for key in ("kind", "locusKind", "primaryParam", "secondaryParam",
                                "period", "converged", "status", "curveIndex")
                        @test haskey(pt, key)
                    end
                    @test haskey(pt, "testValue")   # may be null for NaN, must be present
                    @test pt["status"] in ("sampled", "interpolated", "unavailable")
                    @test pt["curveIndex"] isa Integer
                    @test isfinite(Float64(pt["primaryParam"]))
                    @test isfinite(Float64(pt["secondaryParam"]))
                end
            end

            @testset "Session round-trip preserves special points" begin
                serialized = DynamicsKitWorkbench._serialize_workbench_session(session)
                @test haskey(serialized["data"], "codim2_special_points")
                raw_sps = serialized["data"]["codim2_special_points"]
                @test raw_sps isa AbstractVector
                @test length(raw_sps) == length(session.data["codim2_curves"])

                restored = DynamicsKitWorkbench._deserialize_workbench_session(serialized)
                @test haskey(restored.data, "codim2_special_points")
                r_sps = restored.data["codim2_special_points"]
                @test length(r_sps) == length(session.data["codim2_special_points"])
                for (orig_pts, rest_pts) in zip(session.data["codim2_special_points"], r_sps)
                    @test length(orig_pts) == length(rest_pts)
                    for (o, r) in zip(orig_pts, rest_pts)
                        @test o.kind == r.kind
                        @test o.locus_kind == r.locus_kind
                        @test o.primary_param ≈ r.primary_param atol=1e-12
                        @test o.secondary_param ≈ r.secondary_param atol=1e-12
                        @test o.status == r.status
                        @test o.period == r.period
                        @test o.converged == r.converged
                    end
                end
            end

            @testset "Slice-tracking curves produce empty special-points list" begin
                st_payload = Dict{String, Any}(
                    "analysisType" => "codim2_curves",
                    "systemKey" => "henon",
                    "systemOptions" => Dict{String, Any}(),
                    "runConfig" => Dict{String, Any}(
                        "analysisParams" => Dict{String, Any}("a" => 0.4, "b" => 0.3),
                        "mapAParam" => "a", "mapBParam" => "b",
                        "mapAMin" => 0.05, "mapAMax" => 1.0,
                        "mapASteps" => 20, "mapBMin" => 0.1, "mapBMax" => 0.5,
                        "mapBSteps" => 12, "mapIterations" => 60, "mapTransient" => 50,
                        "mapMaxPeriod" => 8,
                        "codim2Periods" => [1], "codim2Kind" => "pd",
                        "codim2Engine" => "slice_tracking",
                        "cacheSalt" => string(time_ns()),
                    ),
                )
                st_session = DynamicsKitWorkbench._run_workbench_analysis(st_payload)
                st_sps = st_session.data["codim2_special_points"]
                @test length(st_sps) == length(st_session.data["codim2_curves"])
                @test all(isempty, st_sps)
                @test !any(
                    key -> startswith(String(key), "codim2SpecialPointError"),
                    keys(st_session.data["diagnostics"]),
                )
            end

            invalid = DynamicsKitWorkbench._serialize_workbench_session(session)
            delete!(invalid["data"], "codim2_special_points")
            @test_throws KeyError DynamicsKitWorkbench._deserialize_workbench_session(
                invalid)

        end
    end
end
