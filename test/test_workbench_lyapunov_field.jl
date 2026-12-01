@testset "Lyapunov field: method schema, coercion, payload, and cache normalization" begin

    @testset "Schema: mapLyapunovMethod applies to lyapunov_field on both system kinds" begin
        schema = DynamicsKitWorkbench._workbench_analysis_option_schema()
        @test DynamicsKitWorkbench._workbench_lyapunov_method_applies("lyapunov_field", "continuous")
        @test DynamicsKitWorkbench._workbench_lyapunov_method_applies("lyapunov_field", "discrete")
        @test !DynamicsKitWorkbench._workbench_lyapunov_method_applies("bifurcation_map", "continuous")
        @test !DynamicsKitWorkbench._workbench_lyapunov_method_applies("bifurcation_map", "discrete")
        @test !DynamicsKitWorkbench._workbench_lyapunov_method_applies("lyapunov_diagram", "continuous")
        method_descriptors = filter(d -> get(d, "key", "") == "mapLyapunovMethod", schema)
        @test length(method_descriptors) == 2
        @test sort([only(get(d, "systemKinds", String[])) for d in method_descriptors]) == ["continuous", "discrete"]
        for d in method_descriptors
            @test get(d, "appliesTo", String[]) == ["lyapunov_field"]
            @test get(d, "default", nothing) == "auto"
            @test [o["value"] for o in get(d, "options", Dict[])] == ["auto", "variational", "two_trajectory"]
        end
    end

    @testset "Schema: computeBackend applies to lyapunov_field on both system kinds" begin
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("lyapunov_field", "continuous")
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("lyapunov_field", "discrete")
    end

    @testset "Normalize lyapunov method: non-applicable analyses get reset to auto" begin
        rc = Dict{String, Any}("mapLyapunovMethod" => "variational")
        @test DynamicsKitWorkbench._workbench_normalize_lyapunov_method("lyapunov_field", "continuous", rc)["mapLyapunovMethod"] == "variational"
        @test DynamicsKitWorkbench._workbench_normalize_lyapunov_method("lyapunov_field", "discrete", rc)["mapLyapunovMethod"] == "variational"
        @test DynamicsKitWorkbench._workbench_normalize_lyapunov_method("bifurcation_map", "continuous", rc)["mapLyapunovMethod"] == "auto"
        @test DynamicsKitWorkbench._workbench_normalize_lyapunov_method("bifurcation_map", "discrete", rc)["mapLyapunovMethod"] == "auto"
        # Original dict is not mutated.
        @test rc["mapLyapunovMethod"] == "variational"
        # Missing key passes through unchanged.
        rc_no_method = Dict{String, Any}("someOtherKey" => 1)
        result = DynamicsKitWorkbench._workbench_normalize_lyapunov_method("bifurcation_map", "continuous", rc_no_method)
        @test !haskey(result, "mapLyapunovMethod")
    end

    @testset "LyapunovFieldResult serialization round-trip carries method and normalization" begin
        a_grid = collect(range(0.0, 1.0, length=3))
        b_grid = collect(range(0.0, 1.0, length=3))
        exps = zeros(Float64, 3, 3)
        status = zeros(Int, 3, 3)
        est_status = zeros(Int, 3, 3)
        samples = ones(Int, 3, 3)
        result_var = DynamicsKitWorkbench._workbench_lyapunov_field_result(
            a_grid, b_grid, exps, status, est_status, samples,
            1e-3, "TestSys", (:a, :b), DynamicsKitWorkbench.Dates.now();
            compute_backend=:cpu, lyapunov_method=:variational, normalization=:flow_time
        )
        result_tt = DynamicsKitWorkbench._workbench_lyapunov_field_result(
            a_grid, b_grid, exps, status, est_status, samples,
            1e-3, "TestSys", (:a, :b), DynamicsKitWorkbench.Dates.now();
            compute_backend=:cpu, lyapunov_method=:two_trajectory, normalization=:per_return
        )
        serialized_var = DynamicsKitWorkbench._serialize_lyapunov_field_result(result_var)
        serialized_tt = DynamicsKitWorkbench._serialize_lyapunov_field_result(result_tt)

        @test serialized_var["lyapunovMethod"] == "variational"
        @test serialized_var["normalization"] == "flow_time"
        @test serialized_tt["lyapunovMethod"] == "two_trajectory"
        @test serialized_tt["normalization"] == "per_return"

        rt_var = DynamicsKitWorkbench._deserialize_lyapunov_field_result(serialized_var)
        rt_tt = DynamicsKitWorkbench._deserialize_lyapunov_field_result(serialized_tt)

        @test DynamicsKitWorkbench._lyapunov_field_method(rt_var) == :variational
        @test DynamicsKitWorkbench._lyapunov_field_normalization(rt_var) == :flow_time
        @test DynamicsKitWorkbench._lyapunov_field_method(rt_tt) == :two_trajectory
        @test DynamicsKitWorkbench._lyapunov_field_normalization(rt_tt) == :per_return
    end

    @testset "LyapunovFieldResult deserialization backward compat: missing fields default to two_trajectory/unspecified" begin
        a_grid = collect(range(0.0, 1.0, length=2))
        b_grid = collect(range(0.0, 1.0, length=2))
        old_data = Dict{String, Any}(
            "aGrid" => a_grid,
            "bGrid" => b_grid,
            "exponents" => [0.1 0.2; 0.3 0.4],
            "classificationStatusCodes" => [1 1; 1 1],
            "estimationStatusCodes" => [0 0; 0 0],
            "sampleCounts" => [10 10; 10 10],
            "neutralTolerance" => 1e-3,
            "systemName" => "OldSys",
            "paramNames" => ["a", "b"],
            "timestamp" => "2023-01-01T00:00:00.0",
            "computeBackend" => "cpu"
            # No lyapunovMethod, no normalization
        )
        result = DynamicsKitWorkbench._deserialize_lyapunov_field_result(old_data)
        @test DynamicsKitWorkbench._lyapunov_field_method(result) == :two_trajectory
        @test DynamicsKitWorkbench._lyapunov_field_normalization(result) == :unspecified

        old_data["lyapunovMethod"] = "invalid"
        @test_throws ErrorException DynamicsKitWorkbench._deserialize_lyapunov_field_result(old_data)
        old_data["lyapunovMethod"] = "two_trajectory"
        old_data["normalization"] = "invalid"
        @test_throws ErrorException DynamicsKitWorkbench._deserialize_lyapunov_field_result(old_data)
    end

    @testset "Runner: lyapunov_field with discrete system (smoke test, no GPU needed)" begin
        with_temp_workbench_dirs() do _dirs
            base_run_config = Dict{String, Any}(
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.1,
                "mapAMax" => 0.3,
                "mapASteps" => 2,
                "mapBMin" => 0.1,
                "mapBMax" => 0.3,
                "mapBSteps" => 2,
                "mapLyapunovIterations" => 20,
                "mapLyapunovTransient" => 5,
                "mapGridCache" => false
            )
            discrete_sys = DiscreteMap(
                (x, p) -> SVector(p[1] * x[1] * (1 - x[1])),
                1, [:a, :b], "Test Logistic"
            )
            data, _ = DynamicsKitWorkbench._run_lyapunov_field_analysis(
                discrete_sys, "test_logistic",
                Dict{String, Any}(), Dict{String, Any}(),
                [0.2, 0.2], base_run_config
            )
            result = data["lyapunov_field"]
            @test result isa LyapunovFieldResult
            @test DynamicsKitWorkbench._lyapunov_field_method(result) == :variational
            @test DynamicsKitWorkbench._lyapunov_field_normalization(result) in (:per_iteration, :unspecified)

            for method in ("variational", "two_trajectory")
                explicit = merge(base_run_config, Dict{String, Any}("mapLyapunovMethod" => method))
                data, _ = DynamicsKitWorkbench._run_lyapunov_field_analysis(
                    discrete_sys, "test_logistic",
                    Dict{String, Any}(), Dict{String, Any}(),
                    [0.2, 0.2], explicit
                )
                @test DynamicsKitWorkbench._lyapunov_field_method(data["lyapunov_field"]) == Symbol(method)
            end
        end
    end

    @testset "Grid cache keys on the requested Lyapunov method" begin
        sys = DiscreteMap((x, p) -> SVector(p[1] * x[1] * (1 - x[1])), 1, [:a, :b], "Test Logistic")
        specs = map(("auto", "two_trajectory")) do method
            cfg = BifurcationMapConfig(a_min=0.1, a_max=0.3, a_steps=2, b_min=0.1, b_max=0.3, b_steps=2,
                                       a_index=1, b_index=2, base_params=[0.2, 0.2],
                                       lyapunov_enabled=true, lyapunov_method=Symbol(method))
            DynamicsKitWorkbench._lyapunov_field_grid_cache_spec(
                sys, "test_logistic", Dict{String, Any}(), Dict{String, Any}(), [0.2, 0.2], cfg)
        end
        @test specs[1]["familyMetadata"]["lyapunovMethod"] == "auto"
        @test specs[2]["familyMetadata"]["lyapunovMethod"] == "two_trajectory"
        @test specs[1]["familyMetadata"] != specs[2]["familyMetadata"]
    end

    @testset "LyapunovDiagramResult serialization round-trip carries the method" begin
        result = LyapunovDiagramResult([0.1, 0.2], [-0.1, 0.3], [:periodic, :chaotic], [:ok, :ok], [10, 10],
                                       1e-3, "Test", :a, DynamicsKitWorkbench.now(), :variational)
        data = DynamicsKitWorkbench._serialize_lyapunov_diagram_result(result)
        @test data["lyapunovMethod"] == "variational"
        @test DynamicsKitWorkbench._deserialize_lyapunov_diagram_result(data).lyapunov_method == :variational
        delete!(data, "lyapunovMethod")
        @test DynamicsKitWorkbench._deserialize_lyapunov_diagram_result(data).lyapunov_method == :two_trajectory
    end

    @testset "Runner: lyapunov_field rejects unknown mapLyapunovMethod" begin
        discrete_sys = DiscreteMap(
            (x, p) -> SVector(p[1] * x[1] * (1 - x[1])),
            1, [:a, :b], "Test Logistic"
        )
        bad_config = Dict{String, Any}(
            "mapAParam" => "a", "mapBParam" => "b",
            "mapAMin" => 0.1, "mapAMax" => 0.2, "mapASteps" => 1,
            "mapBMin" => 0.1, "mapBMax" => 0.2, "mapBSteps" => 1,
            "mapLyapunovMethod" => "invalid_unknown_method",
            "mapGridCache" => false
        )
        @test_throws ErrorException DynamicsKitWorkbench._run_lyapunov_field_analysis(
            discrete_sys, "test_logistic",
            Dict{String, Any}(), Dict{String, Any}(),
            [0.2, 0.2], bad_config
        )
    end

    @testset "Runner: continuous automatic method forwards to the GPU ensemble seam" begin
        @test_throws ArgumentError DynamicsKitWorkbench._workbench_compute_backend(
            Dict{String, Any}("computeBackend" => "_ka_cpu_test")
        )
        with_temp_workbench_dirs() do _dirs
            sys = rossler_oscillator()
            cfg = Dict{String, Any}(
                "mapAParam" => "a",
                "mapBParam" => "c",
                "mapAMin" => 0.2,
                "mapAMax" => 0.2,
                "mapASteps" => 0,
                "mapBMin" => 3.0,
                "mapBMax" => 3.0,
                "mapBSteps" => 0,
                "mapLyapunovMethod" => "auto",
                "mapLyapunovIterations" => 8,
                "mapLyapunovTransient" => 3,
                "computeBackend" => "_ka_cpu_test",
                "mapGridCache" => false
            )
            data, _ = withenv("DYNAMICSKIT_WORKBENCH_ENABLE_TEST_BACKEND" => "true") do
                DynamicsKitWorkbench._run_lyapunov_field_analysis(
                    sys, "rossler",
                    Dict{String, Any}(), Dict{String, Any}(),
                    [0.2, 0.2, 3.0], cfg
                )
            end
            result = data["lyapunov_field"]
            @test DynamicsKitWorkbench._lyapunov_field_method(result) == :variational
            @test DynamicsKitWorkbench._lyapunov_field_normalization(result) == :flow_time
            @test result.compute_backend == :_ka_cpu_test
            @test result.sample_counts == fill(8, 1, 1)
        end
    end

    @testset "Runner: GPU + two_trajectory on continuous system surfaces clear error" begin
        sys = radial_oscillator()
        bad_config = Dict{String, Any}(
            "mapAParam" => "μ",
            "mapBParam" => "μ",   # will fail on distinct-axes check first, so use a 2-param sys
            "mapAMin" => 0.1, "mapAMax" => 0.2, "mapASteps" => 1,
            "mapBMin" => 0.1, "mapBMax" => 0.2, "mapBSteps" => 1,
            "mapLyapunovMethod" => "two_trajectory",
            "computeBackend" => "cuda",
            "mapGridCache" => false
        )
        # We do not have a two-parameter continuous system in fixtures; we just verify
        # the early validation fires for the right reason (two_trajectory + explicit GPU).
        # Build a 2-param continuous system inline.
        function f2!(du, u, p, t)
            du[1] = u[2] + u[1] * (p[1] - u[1]^2 - u[2]^2)
            du[2] = -u[1] + u[2] * (p[2] - u[1]^2 - u[2]^2)
        end
        section = PoincareSection((u, t, _) -> u[2]; direction=:up, projection=[1], template=[0.0, 0.0])
        two_param_sys = ContinuousODE(f2!, 2, section, [:μ, :ν], "Two-param oscillator";
            tspan_hint=8.0, default_initial_state=[1.0, 0.1], default_params=[0.25, 0.25])

        cfg = Dict{String, Any}(
            "mapAParam" => "μ",
            "mapBParam" => "ν",
            "mapAMin" => 0.1, "mapAMax" => 0.3, "mapASteps" => 1,
            "mapBMin" => 0.1, "mapBMax" => 0.3, "mapBSteps" => 1,
            "mapLyapunovMethod" => "two_trajectory",
            "computeBackend" => "cuda",
            "mapGridCache" => false
        )
        err = nothing
        try
            DynamicsKitWorkbench._run_lyapunov_field_analysis(
                two_param_sys, "test_two_param",
                Dict{String, Any}(), Dict{String, Any}(),
                [0.25, 0.25], cfg
            )
        catch e
            err = e
        end
        @test !isnothing(err)
        @test occursin("two-trajectory", lowercase(string(err)))
    end

end
