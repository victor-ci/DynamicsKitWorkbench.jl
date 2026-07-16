@testset "Package quality" begin
    # `persistent_tasks` re-precompiles the package in a subprocess (minutes of redundant work + a CI
    # timeout risk); the workbench starts its HTTP server only via an explicit `launch_workbench` call,
    # never at load, so the check adds cost without value here.
    Aqua.test_all(DynamicsKitWorkbench; ambiguities=false, persistent_tasks=false)

    @testset "DynamicsKit is a reproducible registry dependency" begin
        # DynamicsKit is a registered package resolved from the General registry: no `[sources]`
        # override for it, and the committed Manifest pins an exact version with no local path and no
        # git-repo tracking. A path source would pin to a local checkout; a `[sources]`/repo pin would
        # reintroduce the private-repo git-auth dance. Either breaks CI and downstream consumers.
        project_text = read(joinpath(@__DIR__, "..", "Project.toml"), String)
        sources_match = match(r"(?ms)^\[sources\]\s*(.*?)(?:^\[|\z)", project_text)
        if !isnothing(sources_match)
            @test isnothing(match(r"(?m)^DynamicsKit\s*=", sources_match.captures[1]))
        end

        manifest_text = read(joinpath(@__DIR__, "..", "Manifest.toml"), String)
        dynamicskit_entries = collect(eachmatch(r"(?ms)^\[\[deps\.DynamicsKit\]\]\s*(.*?)(?:^\[\[|\z)", manifest_text))
        @test !isempty(dynamicskit_entries)
        for entry in dynamicskit_entries
            body = entry.captures[1]
            @test !occursin(r"(?m)^\s*path\s*=", body)
            @test !occursin(r"(?m)^\s*repo-url\s*=", body)
        end
    end
end
