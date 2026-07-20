# Relocated from the analysis library's `test_basins_map_refine.jl`: the workbench analysis runner
# (`_run_bifurcation_map_analysis`) is exercised here, against the workbench package, rather than in
# the library suite where it no longer belongs.
@testset "Workbench analysis runner" begin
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

    # Codim-2 organising-points detection.
    # Only run against the local DynamicsKit checkout; pinned 0.2.0 does not have
    # codim2_special_points.  The guard keeps the test file loadable in CI without
    # any engine-detection logic bleeding into the committed test suite.
    if isdefined(DynamicsKit, :codim2_special_points)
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

            @testset "Legacy session without codim2_special_points key restores cleanly" begin
                serialized = DynamicsKitWorkbench._serialize_workbench_session(session)
                delete!(serialized["data"], "codim2_special_points")
                legacy = DynamicsKitWorkbench._deserialize_workbench_session(serialized)
                @test haskey(legacy.data, "codim2_special_points")
                @test isempty(legacy.data["codim2_special_points"])
                plot_payload = DynamicsKitWorkbench._session_payload(legacy)["plot"]
                @test haskey(plot_payload, "codim2SpecialPoints")
                @test isempty(plot_payload["codim2SpecialPoints"])
            end
        end
    end
end
