# Derived-analysis integration for basin reachability and tolerance/regime-margin fields.
# Covers strict source validation, content-addressed cache identity, library-serializer persistence,
# the lazy regime-boundary route, periodicity-only (status_evidence=false) semantics, and the derived
# source backlink. Uses the fast built-in Hénon map preset as the source for every real run.
const M = DynamicsKitWorkbench

_register_session!(session) = lock(M._WORKBENCH_LOCK) do
    M._WORKBENCH_SESSIONS[session.id] = session
end

_henon_map_payload(; run_config=Dict{String, Any}()) = Dict{String, Any}(
    "analysisType" => "bifurcation_map",
    "systemKey" => "henon",
    "systemOptions" => Dict{String, Any}(),
    "runConfig" => merge(Dict{String, Any}(
        "mapAParam" => "a", "mapBParam" => "b",
        "mapAMin" => 0.1, "mapAMax" => 0.4, "mapASteps" => 4,
        "mapBMin" => 0.2, "mapBMax" => 0.3, "mapBSteps" => 3,
        "mapMaxPeriod" => 4, "mapIterations" => 200,
        "threaded" => false, "fileCache" => false,
    ), run_config),
)

@testset "Derived analyses (reachability + tolerance fields)" begin
    @testset "Derived evidence key uses a full SHA-256 digest" begin
        key = M._evidence_key(Dict("branches" => [1, 2, 3], "timestamp" => "volatile"))
        @test length(key) == 64
        @test key == M._evidence_key(Dict("timestamp" => "different", "branches" => [1, 2, 3]))
    end

    @testset "Tolerance map derives from an in-memory (fileCache=false) map source" begin
        with_temp_workbench_dirs() do _
            map_session = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
            @test map_session.result_file === nothing          # fileCache=false: no result_file
            @test map_session.data["bifurcation_map"] isa BifurcationMapResult
            _register_session!(map_session)

            derived = M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map",
                "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "tmSourceSessionId" => map_session.id,
                    "tmToleranceAKind" => "uniform", "tmToleranceAScale" => 0.02,
                    "tmToleranceBKind" => "gaussian", "tmToleranceBScale" => 0.01,
                    "tmSamples" => 64, "tmSeed" => "123",
                    "threaded" => false, "fileCache" => false,
                ),
            ))
            @test derived.analysis_type == "tolerance_map"
            result = derived.data["tolerance_map"]
            @test result isa ToleranceMapResult
            @test result.status_evidence == false               # periodicity-only, declared honestly
            @test derived.data["source_session_id"] == map_session.id

            plot = M._plot_payload(derived)
            @test plot["kind"] == "toleranceHeatmap"
            @test haskey(plot["layers"], "unknownProbability")
            @test haskey(plot["layers"], "oodProbability")
            @test haskey(plot, "wilson")
            @test plot["statusEvidence"] == false
            @test plot["toleranceA"]["kind"] == "uniform"
            @test plot["toleranceB"]["kind"] == "gaussian"
            @test plot["seed"] == "123"

            # Session payload exposes the derived source backlink and is render-only.
            sp = M._session_payload(derived)
            @test sp["sourceSessionId"] == map_session.id
            @test sp["supportsRefinement"] == false
        end
    end

    @testset "Zero tolerance is accepted (exact / no-jitter component)" begin
        with_temp_workbench_dirs() do _
            map_session = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
            _register_session!(map_session)
            derived = M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "tmSourceSessionId" => map_session.id,
                    "tmToleranceAScale" => 0.0, "tmToleranceBScale" => 0.0,
                    "tmSamples" => 16, "threaded" => false, "fileCache" => false),
            ))
            @test derived.data["tolerance_map"] isa ToleranceMapResult
        end
    end

    @testset "Tolerance map cache keys on source evidence content, not session id" begin
        with_temp_workbench_dirs() do _
            # Two independent map runs with identical content but different session ids.
            m1 = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => "a")))
            m2 = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => "b")))
            @test m1.id != m2.id
            _register_session!(m1); _register_session!(m2)

            tol_cfg = Dict{String, Any}(
                "tmToleranceAScale" => 0.02, "tmSamples" => 32, "threaded" => false, "fileCache" => true)

            d1 = M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => merge(copy(tol_cfg), Dict("tmSourceSessionId" => m1.id))))
            @test d1.cache_hit == false                          # first: miss + write

            d2 = M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => merge(copy(tol_cfg), Dict("tmSourceSessionId" => m2.id))))
            @test d2.cache_hit == true                           # identical evidence, different id: HIT

            # Different tolerance config on the same source => cache miss.
            d3 = M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => merge(copy(tol_cfg),
                    Dict("tmSourceSessionId" => m1.id, "tmToleranceAScale" => 0.05))))
            @test d3.cache_hit == false
        end
    end

    @testset "Tolerance map persists through library serializer (save/load)" begin
        with_temp_workbench_dirs() do paths
            map_session = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
            _register_session!(map_session)
            derived = M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "tmSourceSessionId" => map_session.id, "tmToleranceAScale" => 0.02,
                    "tmSamples" => 32, "threaded" => false, "fileCache" => false)))

            file = joinpath(paths.results, "tol.jld2")
            M._save_workbench_session(derived, file)
            reloaded = M._load_workbench_session(file)
            @test reloaded.analysis_type == "tolerance_map"
            @test reloaded.data["tolerance_map"] isa ToleranceMapResult
            @test reloaded.data["source_session_id"] == map_session.id
            orig = derived.data["tolerance_map"]
            back = reloaded.data["tolerance_map"]
            @test back.n_samples == orig.n_samples
            @test back.seed == orig.seed
            @test size(back.nominal_probability) == size(orig.nominal_probability)
        end
    end

    @testset "Lazy regime-boundary route (in-memory + restored map sessions)" begin
        with_temp_workbench_dirs() do paths
            map_session = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
            _register_session!(map_session)

            eu = M._regime_boundary_route_payload(map_session, Dict{String, Any}("mode" => "euclidean"))
            @test eu["kind"] == "regimeBoundary"
            @test eu["mode"] == "euclidean"
            @test haskey(eu, "z") && haskey(eu, "valid") && haskey(eu, "edgeCensored")
            @test eu["statusEvidence"] == false
            @test haskey(eu["summary"], "nBoundary")

            a_view = M._regime_boundary_route_payload(map_session, Dict{String, Any}("mode" => "a"))
            b_view = M._regime_boundary_route_payload(map_session, Dict{String, Any}("mode" => "b"))
            @test a_view["mode"] == "a" && b_view["mode"] == "b"

            # Config caching: same config memoised on the live session.
            cache = map_session.data["_regime_boundary_cache"]
            @test cache isa AbstractDict && !isempty(cache)

            # Edge-policy variants produce distinct cached configs.
            M._regime_boundary_route_payload(map_session,
                Dict{String, Any}("mode" => "euclidean", "edgePolicy" => "ignore"))
            @test length(map_session.data["_regime_boundary_cache"]) >= 2

            # Strict query validation.
            @test_throws ArgumentError M._regime_boundary_route_payload(map_session,
                Dict{String, Any}("mode" => "sideways"))
            @test_throws ArgumentError M._regime_boundary_route_payload(map_session,
                Dict{String, Any}("mode" => "euclidean", "edgePolicy" => "nonsense"))

            # Restored (reloaded) map session still serves margins lazily.
            file = joinpath(paths.results, "map.jld2")
            M._save_workbench_session(map_session, file)
            restored = M._load_workbench_session(file)
            restored_view = M._regime_boundary_route_payload(restored, Dict{String, Any}("mode" => "euclidean"))
            @test restored_view["kind"] == "regimeBoundary"
        end
    end

    @testset "Regime-boundary route rejects non-map sessions" begin
        with_temp_workbench_dirs() do _
            atlas_session = M._run_workbench_analysis(henon_atlas_payload())
            @test_throws ArgumentError M._regime_boundary_route_payload(
                atlas_session, Dict{String, Any}("mode" => "euclidean"))
        end

        @testset "Measured mode CSV aligns with and persists on a map session" begin
            with_temp_workbench_dirs() do paths
                map_session = M._run_workbench_analysis(_henon_map_payload(;
                    run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
                view = M._mode_assimilation_route_payload(map_session, Dict{String, Any}(
                    "csv" => "parameter,mode,weight\n0.10,P1,1\n0.20,P1,1\n0.35,P2,2\n",
                    "varyingParameter" => "a",
                    "fixedValue" => 0.25,
                    "source" => "Bench capture",
                    "experimentalScale" => 1.0,
                    "transitionTolerance" => 0.02,
                ))
                @test view["kind"] == "modeAlignment"
                @test view["parameterName"] == "a"
                @test view["fixedParameterName"] == "b"
                @test view["experiment"]["source"] == "Bench capture"
                @test length(view["experiment"]["statuses"]) == 3
                @test view["summary"]["observationCount"] == 3
                @test view["statusEvidence"] == false
                @test map_session.data["mode_assimilation"] isa ModeSequenceAlignment

                session_payload = M._session_payload(map_session)
                @test session_payload["modeAssimilationView"]["kind"] == "modeAlignment"

                file = joinpath(paths.results, "map-with-modes.jld2")
                M._save_workbench_session(map_session, file)
                restored = M._load_workbench_session(file)
                @test restored.data["mode_assimilation"] isa ModeSequenceAlignment
                @test M._session_payload(restored)["modeAssimilationView"]["experiment"]["source"] ==
                    "Bench capture"
            end
        end

        @testset "Measured mode route can attach hardware acceptance" begin
            with_temp_workbench_dirs() do paths
                sys = henon_map()
                a_grid = collect(0.0:0.1:1.0)
                b_grid = [0.2, 0.3]
                periodicity = fill(1, length(a_grid), length(b_grid))
                periodicity[6:end, :] .= 2
                map_result = BifurcationMapResult(
                    a_grid,
                    b_grid,
                    periodicity,
                    4,
                    "Constructed acceptance map",
                    (:a, :b),
                    M.Dates.now(),
                )
                map_session = M.WorkbenchSession(
                    string(M.uuid4()),
                    "bifurcation_map",
                    "henon",
                    "Hénon map",
                    sys,
                    Dict{String, Any}(),
                    Dict{String, Any}(),
                    [1.0, 0.3],
                    Dict{String, Any}(),
                    Dict{String, Any}(
                        "bifurcation_map" => map_result,
                        "diagnostics" => Dict{String, Any}(),
                    ),
                    M.WorkbenchSnapshot[],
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
                certificate = RobustChaosRegionResult(
                    [RobustChaosRegion(
                        1, :certified, 0.9,
                        0.0, 1.0, 0.2, 0.3,
                        0.1, length(a_grid) * length(b_grid), 0, 0,
                        :pass, 1.0, 1.0, 0.1, 9, 9, 9,
                        :pass, 1, 1, 1.0, 0,
                        :pass, 1, 1.0, 1.0, 9, 9, 9,
                        0.1, false,
                        String[],
                        Dict{String, Any}[Dict("layer" => "overall", "verdict" => "certified")],
                    )],
                    "Constructed acceptance map",
                    (:a, :b),
                    1, 0, 1, 1, false, 0, 0, 0,
                    :two_trajectory,
                    :per_iteration,
                    :ignore,
                    M.Dates.now(),
                    Dict{String, Any}[Dict("layer" => "overall", "region_count" => 1)],
                )
                cert_session = M.WorkbenchSession(
                    string(M.uuid4()),
                    "robust_chaos_region",
                    "henon",
                    "Hénon map",
                    sys,
                    Dict{String, Any}(),
                    Dict{String, Any}(),
                    [1.0, 0.3],
                    Dict{String, Any}(),
                    Dict{String, Any}(
                        "robust_chaos_region_result" => certificate,
                        "diagnostics" => Dict{String, Any}(),
                    ),
                    M.WorkbenchSnapshot[],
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
                _register_session!(cert_session)

                view = M._mode_assimilation_route_payload(map_session, Dict{String, Any}(
                    "csv" => "parameter,mode\n0.10,P1\n0.80,P1\n",
                    "varyingParameter" => "a",
                    "fixedValue" => 0.2,
                    "source" => "Bench capture",
                    "hardwareAcceptance" => Dict{String, Any}(
                        "enabled" => true,
                        "certificateSessionId" => cert_session.id,
                        "edgePolicy" => "ignore",
                    ),
                ))
                @test view["acceptance"]["verdict"] == "rejected"
                @test view["acceptance"]["summary"]["mismatchCount"] == 1
                @test view["acceptance"]["mismatches"][1]["marginStatus"] == "outside_margin"
                @test map_session.data["hardware_acceptance"] isa HardwareAcceptanceResult
                # The certificate session is read-only ground truth for this comparison: it must
                # not be mutated by a hardware-acceptance test run against it from another session.
                @test !haskey(cert_session.data, "hardware_acceptance")
                @test !haskey(cert_session.data, "mode_assimilation")

                map_file = joinpath(paths.results, "map-with-acceptance.jld2")
                M._save_workbench_session(map_session, map_file)
                restored_map = M._load_workbench_session(map_file)
                @test restored_map.data["hardware_acceptance"] isa HardwareAcceptanceResult
                @test M._session_payload(restored_map)["modeAssimilationView"]["acceptance"]["verdict"] ==
                    "rejected"

                cert_file = joinpath(paths.results, "certificate-with-acceptance.jld2")
                M._save_workbench_session(cert_session, cert_file)
                restored_cert = M._load_workbench_session(cert_file)
                @test !haskey(restored_cert.data, "hardware_acceptance")
                @test !haskey(restored_cert.data, "mode_assimilation")
            end
        end

        @testset "Measured mode route validation is explicit" begin
            with_temp_workbench_dirs() do _
                map_session = M._run_workbench_analysis(_henon_map_payload(;
                    run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
                base = Dict{String, Any}(
                    "csv" => "parameter,mode\n0.1,P1\n0.2,P2\n",
                    "varyingParameter" => "a",
                    "fixedValue" => 0.25,
                )
                @test_throws ArgumentError M._mode_assimilation_route_payload(
                    map_session, merge(copy(base), Dict("fixedValue" => 9.0)))
                @test_throws ArgumentError M._mode_assimilation_route_payload(
                    map_session, merge(copy(base), Dict("csv" => "parameter,mode\n0.2,P1\n0.1,P2\n")))
                @test_throws ArgumentError M._mode_assimilation_route_payload(
                    map_session, merge(copy(base), Dict("varyingParameter" => "missing")))
                @test_throws ArgumentError M._mode_assimilation_route_payload(
                    map_session, merge(copy(base), Dict("csv" => repeat("x", M._MODE_SEQUENCE_CSV_MAX_BYTES + 1))))
            end
        end
    end

    @testset "Basin reachability derives from an atlas source" begin
        with_temp_workbench_dirs() do paths
            atlas_session = M._run_workbench_analysis(henon_atlas_payload())
            @test !isnothing(atlas_session.current_snapshot)
            @test !isempty(atlas_session.current_snapshot.branches)
            _register_session!(atlas_session)

            derived = M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "branch_reachability",
                "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "brSourceSessionId" => atlas_session.id,
                    "analysisParams" => Dict{String, Any}("a" => 0.3),
                    "bifurcationParam" => "a", "paramMin" => 0.0, "paramMax" => 0.35,
                    "brParamSamples" => [0.1, 0.3],
                    "brXIndex" => 1, "brYIndex" => 2,
                    "brXSteps" => 4, "brYSteps" => 4,
                    "brMaxPeriod" => 2, "brIterations" => 60,
                    "threaded" => false, "fileCache" => false,
                ),
            ))
            @test derived.analysis_type == "branch_reachability"
            result = derived.data["branch_reachability"]
            @test result isa BranchReachabilityResult
            @test derived.data["source_session_id"] == atlas_session.id

            plot = M._plot_payload(derived)
            @test plot["kind"] == "reachability"
            @test length(plot["params"]) == length(result.samples)
            @test !isempty(plot["series"])
            @test !isempty(plot["knots"])
            for branch_series in plot["series"]
                branch_id = branch_series["branchId"]
                expected = [
                    get(branch_reachability_fractions(sample), branch_id, NaN)
                    for sample in result.samples
                ]
                @test isequal(branch_series["fractions"], expected)
            end
            # Seven-category census sums to the full seed denominator.
            for knot in plot["knots"]
                c = knot["counts"]
                s = c["matched"] + c["unmatched"] + c["aperiodic"] + c["diverged"] +
                    c["unresolved"] + c["stabilityMismatch"] + c["outsideCoverage"]
                @test s == c["total"]
            end
            @test plot["sourceReuse"]["sourceSessionId"] == atlas_session.id
            @test derived.data["diagnostics"]["seedGrid"]["xBoundsDerived"] == true

            # Persist through the library serializer.
            file = joinpath(paths.results, "reach.jld2")
            M._save_workbench_session(derived, file)
            reloaded = M._load_workbench_session(file)
            @test reloaded.data["branch_reachability"] isa BranchReachabilityResult
            @test reloaded.data["source_session_id"] == atlas_session.id
        end
    end

    @testset "Strict source validation fails explicitly" begin
        with_temp_workbench_dirs() do _
            atlas_session = M._run_workbench_analysis(henon_atlas_payload())
            _register_session!(atlas_session)
            map_session = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
            _register_session!(map_session)

            # Missing source id.
            @test_throws ErrorException M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}("tmSamples" => 8, "fileCache" => false)))

            # Unknown source id.
            @test_throws ErrorException M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "tmSourceSessionId" => "no-such-session", "tmSamples" => 8, "fileCache" => false)))

            # Wrong source type: tolerance map fed an atlas session.
            @test_throws ErrorException M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "tolerance_map", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "tmSourceSessionId" => atlas_session.id, "tmSamples" => 8, "fileCache" => false)))

            # Wrong source type: reachability fed a map session.
            @test_throws ErrorException M._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "branch_reachability", "systemKey" => "henon",
                "systemOptions" => Dict{String, Any}(),
                "runConfig" => Dict{String, Any}(
                    "brSourceSessionId" => map_session.id,
                    "bifurcationParam" => "a", "paramMin" => 0.0, "paramMax" => 0.35,
                    "brParamSamples" => [0.2], "brXMin" => -1.0, "brXMax" => 1.0,
                    "brYMin" => -1.0, "brYMax" => 1.0, "fileCache" => false)))
        end
    end

    @testset "Field-level source validation (import source, base params)" begin
        with_temp_workbench_dirs() do _
            map_session = M._run_workbench_analysis(_henon_map_payload(;
                run_config=Dict{String, Any}("cacheSalt" => string(time_ns()))))
            _register_session!(map_session)
            sys = map_session.system
            opts = map_session.system_options
            base = map_session.base_params

            # Baseline: matching identity resolves.
            src = M._resolve_derived_source("tolerance_map", sys, "henon", opts,
                Dict{String, Any}(), base, Dict{String, Any}("tmSourceSessionId" => map_session.id))
            @test src.source_analysis_type == "bifurcation_map"

            # Import-source fingerprint mismatch: source now claims imported provenance.
            map_session.import_source = Dict{String, Any}("id" => "imported:deadbeef")
            @test_throws ArgumentError M._resolve_derived_source("tolerance_map", sys, "henon", opts,
                Dict{String, Any}(), base, Dict{String, Any}("tmSourceSessionId" => map_session.id))
            map_session.import_source = Dict{String, Any}()   # restore

            # Base-parameter mismatch.
            @test_throws ArgumentError M._resolve_derived_source("tolerance_map", sys, "henon", opts,
                Dict{String, Any}(), base .+ 1.0, Dict{String, Any}("tmSourceSessionId" => map_session.id))

            # System-options mismatch.
            @test_throws ArgumentError M._resolve_derived_source("tolerance_map", sys, "henon",
                Dict{String, Any}("b" => 0.9), Dict{String, Any}(), base,
                Dict{String, Any}("tmSourceSessionId" => map_session.id))
        end
    end

    @testset "ContinuousODE reachability config wires ODE fields and derived grid" begin
        sys = radial_oscillator()
        run_config = Dict{String, Any}(
            "bifurcationParam" => "μ", "paramMin" => 0.05, "paramMax" => 0.5,
            "brParamSamples" => [0.2, 0.4], "brXIndex" => 1, "brYIndex" => 2,
            "brXMin" => -1.5, "brXMax" => 1.5, "brYMin" => -1.5, "brYMax" => 1.5,
            "brXSteps" => 6, "brYSteps" => 6, "brMaxPeriod" => 1, "brIterations" => 50,
            "solver" => "auto", "reltol" => 1e-7, "abstol" => 1e-7, "threaded" => false)
        config, grid = M._branch_reachability_config(sys, [0.25], run_config, BranchResult[], String[])
        @test config isa BranchReachabilityConfig
        @test config.x_index == 1 && config.y_index == 2
        @test config.x_min == -1.5 && config.x_max == 1.5
        @test config.ode_reltol == 1e-7 && config.ode_abstol == 1e-7
        @test grid["xBoundsDerived"] == false
    end

    @testset "Seed-grid bounds are derived from source branch coordinates" begin
        with_temp_workbench_dirs() do _
            atlas_session = M._run_workbench_analysis(henon_atlas_payload())
            branches = BranchResult[e.branch for e in atlas_session.current_snapshot.branches]
            run_config = Dict{String, Any}(
                "bifurcationParam" => "a", "paramMin" => 0.0, "paramMax" => 0.35,
                "brParamSamples" => [0.2], "brXIndex" => 1, "brYIndex" => 2,
                "brXSteps" => 4, "brYSteps" => 4, "threaded" => false)
            config, grid = M._branch_reachability_config(
                atlas_session.system, atlas_session.base_params, run_config, branches,
                String[e.id for e in atlas_session.current_snapshot.branches])
            @test config.x_min < config.x_max
            @test grid["xBoundsDerived"] == true
        end
    end
end
