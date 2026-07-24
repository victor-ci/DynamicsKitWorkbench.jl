@testset "Adaptive operating map" begin
    # Minimal discrete system whose dynamics are trivially predictable for testing.
    # map(x, p) = x * p[1], so period is 1 for |p[1]| < 1, diverges otherwise.
    trivial_sys = DiscreteMap(
        (x, p) -> SVector(x[1] * p[1]),
        1, [:a, :b], "Trivial linear"
    )

    base_run_config = Dict{String, Any}(
        "mapAParam" => "a",
        "mapBParam" => "b",
        "mapAMin" => 0.1,
        "mapAMax" => 0.9,
        "mapASteps" => 2,
        "mapBMin" => 0.1,
        "mapBMax" => 0.9,
        "mapBSteps" => 2,
        "mapMaxPeriod" => 4,
        "mapIterations" => 8,
        "mapSamplingMode" => "adaptive",
        "mapAdaptiveTotalBudget" => 50,
        "mapAdaptiveMaxDepth" => 2,
    )

    @testset "Runner produces AdaptiveMapResult in session data" begin
        data, diag = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        @test haskey(data, "adaptive_map")
        @test data["adaptive_map"] isa AdaptiveMapResult
        # Coarse result is also stored for downstream analyses (regime boundary, etc.)
        @test haskey(data, "bifurcation_map")
        @test data["bifurcation_map"] isa BifurcationMapResult
    end

    @testset "Adaptive result has expected structural fields" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        ar = data["adaptive_map"]::AdaptiveMapResult
        @test ar.total_budget == 50
        @test ar.budget_used <= ar.total_budget
        @test ar.max_depth_allowed == 2
        @test !isempty(ar.samples)
        @test !isempty(ar.leaf_cells)
    end

    @testset "Uniform path still works after adaptive dispatch logic added" begin
        uniform_config = merge(deepcopy(base_run_config), Dict{String, Any}(
            "mapSamplingMode" => "uniform"
        ))
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], uniform_config
        )
        @test haskey(data, "bifurcation_map")
        @test data["bifurcation_map"] isa BifurcationMapResult
        @test !haskey(data, "adaptive_map")
    end

    @testset "Budget validation: budget < coarse_grid_count raises error" begin
        bad_config = merge(deepcopy(base_run_config), Dict{String, Any}(
            "mapAdaptiveTotalBudget" => 1
        ))
        @test_throws ErrorException DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], bad_config
        )
    end

    @testset "Adaptive session serialization roundtrip" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        ar = data["adaptive_map"]::AdaptiveMapResult
        # Directly exercise the serializer/deserializer pair.
        serialized = DynamicsKitWorkbench._serialize_adaptive_map_result(ar)
        @test serialized isa AbstractDict
        ar_rt = DynamicsKitWorkbench._deserialize_adaptive_map_result(serialized)
        @test ar_rt isa AdaptiveMapResult
        @test length(ar_rt.samples) == length(ar.samples)
        @test length(ar_rt.leaf_cells) == length(ar.leaf_cells)
        @test ar_rt.budget_used == ar.budget_used
        @test ar_rt.total_budget == ar.total_budget
    end

    @testset "Cache key differs between uniform and adaptive runs" begin
        uniform_config = merge(deepcopy(base_run_config), Dict{String, Any}(
            "mapSamplingMode" => "uniform"
        ))
        adaptive_config = merge(deepcopy(base_run_config), Dict{String, Any}(
            "mapSamplingMode" => "adaptive",
            "mapAdaptiveTotalBudget" => 50,
        ))
        empty_import = Dict{String, Any}()
        k_uniform  = DynamicsKitWorkbench._workbench_result_key("bifurcation_map", "trivial", Dict{String,Any}(), empty_import, [0.5, 0.3], uniform_config)
        k_adaptive = DynamicsKitWorkbench._workbench_result_key("bifurcation_map", "trivial", Dict{String,Any}(), empty_import, [0.5, 0.3], adaptive_config)
        @test k_uniform != k_adaptive
    end

    @testset "Adaptive raster payload: no leafCells key" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        session = DynamicsKitWorkbench.WorkbenchSession(
            "test-payload-id", "bifurcation_map", "trivial", "Trivial",
            trivial_sys, Dict{String, Any}(), Dict{String, Any}(),
            [0.5, 0.3],
            deepcopy(base_run_config),
            data,
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing, nothing, nothing, 1.0, 0.0, nothing, nothing, nothing, false, Dict{String, Any}()
        )
        plot = DynamicsKitWorkbench._plot_payload(session)
        @test plot["kind"] == "adaptiveHeatmap"
        @test !haskey(plot, "leafCells")
        @test haskey(plot, "raster")
        raster = plot["raster"]
        @test haskey(raster, "z")
        @test haskey(raster, "x")
        @test haskey(raster, "y")
        @test haskey(raster, "categoryTable")
        @test haskey(raster, "lodMeta")
        z = raster["z"]
        @test z isa AbstractVector
        @test !isempty(z)
        @test z[1] isa AbstractVector
        @test length(z) == length(raster["y"])
        @test length(z[1]) == length(raster["x"])
        ar = data["adaptive_map"]::AdaptiveMapResult
        code_to_key = Dict(
            Int(row["code"]) => (Int(row["statusCode"]), Int(row["period"]))
            for row in raster["categoryTable"]
        )
        lat_w = maximum(cell.ia1 for cell in ar.leaf_cells)
        lat_h = maximum(cell.ib1 for cell in ar.leaf_cells)
        for py in eachindex(raster["y"]), px in eachindex(raster["x"])
            ia = clamp(floor(Int, (px - 0.5) * lat_w / length(raster["x"])), 0, lat_w - 1)
            ib = clamp(floor(Int, (py - 0.5) * lat_h / length(raster["y"])), 0, lat_h - 1)
            cell = only(filter(c -> c.ia0 <= ia < c.ia1 && c.ib0 <= ib < c.ib1, ar.leaf_cells))
            expected = DynamicsKitWorkbench._leaf_classification(cell, ar.samples)
            @test get(code_to_key, Int(z[py][px]), (0, 0)) == expected
        end

        empty_leaf_result = AdaptiveMapResult(
            ar.samples,
            AdaptiveMapLeafCell[],
            ar.boundary_segments,
            ar.coarse_result,
            ar.total_budget,
            ar.budget_used,
            ar.coarse_evaluations,
            ar.refinement_evaluations,
            ar.budget_exhausted,
            ar.uninspected_cell_count,
            ar.max_depth_reached,
            ar.max_depth_allowed,
            ar.flagged_cells,
            ar.split_cells,
            ar.compute_backend,
            ar.system_name,
            ar.param_names,
            ar.timestamp,
        )
        @test_throws ArgumentError DynamicsKitWorkbench._adaptive_raster_payload(empty_leaf_result)
    end

    @testset "Adaptive raster: bounded dimensions" begin
        large_config = merge(deepcopy(base_run_config), Dict{String, Any}(
            "mapASteps" => 50,
            "mapBSteps" => 50,
            "mapAdaptiveTotalBudget" => 3000,
            "mapAdaptiveMaxDepth" => 6,
        ))
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], large_config
        )
        ar = data["adaptive_map"]::AdaptiveMapResult
        raster_payload = DynamicsKitWorkbench._adaptive_raster_payload(ar)
        @test !isnothing(raster_payload)
        lm = raster_payload["lodMeta"]
        @test lm["rasterW"] <= DynamicsKitWorkbench._ADAPTIVE_RASTER_MAX_DIM
        @test lm["rasterH"] <= DynamicsKitWorkbench._ADAPTIVE_RASTER_MAX_DIM
        @test lm["rasterW"] >= DynamicsKitWorkbench._ADAPTIVE_RASTER_MIN_DIM
        @test lm["rasterH"] >= DynamicsKitWorkbench._ADAPTIVE_RASTER_MIN_DIM
    end

    @testset "Adaptive boundary segment: count bounded by cap" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        session = DynamicsKitWorkbench.WorkbenchSession(
            "test-seg-id", "bifurcation_map", "trivial", "Trivial",
            trivial_sys, Dict{String, Any}(), Dict{String, Any}(),
            [0.5, 0.3],
            deepcopy(base_run_config),
            data,
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing, nothing, nothing, 1.0, 0.0, nothing, nothing, nothing, false, Dict{String, Any}()
        )
        plot = DynamicsKitWorkbench._plot_payload(session)
        bs = plot["boundarySegments"]
        @test bs["renderedCount"] <= DynamicsKitWorkbench._ADAPTIVE_BOUNDARY_CAP
        @test bs["renderedCount"] == bs["originalCount"]
    end

    @testset "Adaptive category table: no period 0 chaos label" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        ar = data["adaptive_map"]::AdaptiveMapResult
        raster_payload = DynamicsKitWorkbench._adaptive_raster_payload(ar)
        @test !isnothing(raster_payload)
        table = raster_payload["categoryTable"]
        for entry in table
            label = entry["label"]
            @test !occursin("chaos", lowercase(label))
            @test !occursin("chaotic", lowercase(label))
        end
    end

    @testset "Adaptive category table: semantic labels and statusCategory" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        ar = data["adaptive_map"]::AdaptiveMapResult
        raster_payload = DynamicsKitWorkbench._adaptive_raster_payload(ar)
        table = raster_payload["categoryTable"]
        for entry in table
            @test haskey(entry, "statusCategory")
            @test entry["statusCategory"] isa String
            @test !isempty(entry["statusCategory"])
            # Periodic entries must have "Period N" label with N > 0.
            if entry["statusCategory"] == "periodic"
                @test startswith(entry["label"], "Period ")
                period_str = entry["label"][length("Period ")+1:end]
                @test tryparse(Int, period_str) !== nothing
                @test parse(Int, period_str) > 0
            end
            # No entry should use bare integer labels.
            @test tryparse(Int, entry["label"]) === nothing
        end
    end

    @testset "Export payload bypasses boundary cap; display payload respects it" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        session = DynamicsKitWorkbench.WorkbenchSession(
            "test-export-id", "bifurcation_map", "trivial", "Trivial",
            trivial_sys, Dict{String, Any}(), Dict{String, Any}(),
            [0.5, 0.3],
            deepcopy(base_run_config),
            data,
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing, nothing, nothing, 1.0, 0.0, nothing, nothing, nothing, false, Dict{String, Any}()
        )
        display_plot = DynamicsKitWorkbench._plot_payload(session; boundary_limit=1)
        export_plot  = DynamicsKitWorkbench._plot_payload(
            session;
            for_export=true,
            boundary_limit=typemax(Int),
            export_width=1600,
            export_height=1000,
        )
        bs_display = display_plot["boundarySegments"]
        bs_export  = export_plot["boundarySegments"]
        @test bs_display["renderedCount"] <= 1
        # Export rendered count must equal original count (all segments).
        @test bs_export["renderedCount"] == bs_export["originalCount"]
        @test !bs_export["capApplied"]
        @test export_plot["raster"]["lodMeta"]["rasterW"] <= 1600
        @test export_plot["raster"]["lodMeta"]["rasterH"] <= 1000

        response = DynamicsKitWorkbench._run_backend_heatmap_export(
            session,
            Dict{String, Any}(
                "format" => "png",
                "width" => 400,
                "height" => 300,
                "scale" => 1,
                "theme" => "light",
            ),
        )
        @test response.status == 200
        bytes = Vector{UInt8}(response.body)
        @test bytes[1:8] == UInt8[0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]
    end

    @testset "Adaptive-view boundary_limit clamps to full count" begin
        data, _ = DynamicsKitWorkbench._run_bifurcation_map_analysis(
            trivial_sys, [0.5, 0.3], deepcopy(base_run_config)
        )
        ar = data["adaptive_map"]::AdaptiveMapResult
        n_total = length(ar.boundary_segments)
        # A limit >= total returns all segments.
        idxs_full, _ = DynamicsKitWorkbench._adaptive_boundary_sample(ar.boundary_segments, typemax(Int))
        @test length(idxs_full) == n_total
        # A limit of 1 returns at most 1 segment (or 0 if no segments exist).
        idxs1, _ = DynamicsKitWorkbench._adaptive_boundary_sample(ar.boundary_segments, 1)
        @test length(idxs1) <= 1
        # When segments exist, limit 1 should return exactly 1.
        if n_total > 0
            @test length(idxs1) == 1
        end
    end

    @testset "Adaptive backend category colors retain the code-zero slot" begin
        rows = Dict{String, Any}[
            Dict("code" => 1, "statusCategory" => "periodic", "period" => 1),
            Dict("code" => 2, "statusCategory" => "periodic", "period" => 2),
        ]
        colors = DynamicsKitWorkbench._backend_adaptive_category_colors(
            rows, Dict{String, Any}("theme" => "light", "stylePreset" => "screen"))
        @test length(colors) == 3
        @test colors[1] == "#82888f"
        @test colors[2] != colors[3]
    end

end
