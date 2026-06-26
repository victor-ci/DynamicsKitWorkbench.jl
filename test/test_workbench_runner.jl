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
end
