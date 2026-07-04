@testset "Package quality" begin
    # `persistent_tasks` re-precompiles the package in a subprocess (minutes of redundant work + a CI
    # timeout risk); the workbench starts its HTTP server only via an explicit `launch_workbench` call,
    # never at load, so the check adds cost without value here.
    Aqua.test_all(DynamicsKitWorkbench; ambiguities=false, persistent_tasks=false)

    @testset "DynamicsKit source is reproducible" begin
        project_text = read(joinpath(@__DIR__, "..", "Project.toml"), String)
        sources_match = match(r"(?ms)^\[sources\]\s*(.*?)(?:^\[|\z)", project_text)
        @test !isnothing(sources_match)
        source_match = match(r"(?m)^DynamicsKit\s*=\s*\{([^}]*)\}", sources_match.captures[1])
        @test !isnothing(source_match)
        source_body = source_match.captures[1]
        @test !occursin(r"(?m)(^|,)\s*path\s*=", source_body)
        @test occursin(r"(?m)(^|,)\s*url\s*=", source_body)
        @test occursin(r"(?m)(^|,)\s*rev\s*=", source_body)

        manifest_text = read(joinpath(@__DIR__, "..", "Manifest.toml"), String)
        dynamicskit_entries = collect(eachmatch(r"(?ms)^\[\[deps\.DynamicsKit\]\]\s*(.*?)(?:^\[\[|\z)", manifest_text))
        @test !isempty(dynamicskit_entries)
        for entry in dynamicskit_entries
            @test !occursin(r"(?m)^\s*path\s*=", entry.captures[1])
        end
    end
end
