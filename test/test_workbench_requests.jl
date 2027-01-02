with_temp_workbench_dirs() do _paths
@testset "Workbench requests" begin
    HTTP = DynamicsKitWorkbench.HTTP
    parse_body(response) = DynamicsKitWorkbench._plain(JSON3.read(String(response.body)))
    json = "Content-Type" => "application/json"

    @testset "A run is released when its log cannot be written" begin
        payload = Dict{String, Any}(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "runConfig" => Dict{String, Any}("bfSteps" => 3, "bfIterations" => 30, "bfTransient" => 20, "fileCache" => false),
        )
        locked_dir = mkpath(joinpath(_paths.root, "locked-logs"))
        chmod(locked_dir, 0o500)
        try
            withenv("DYNAMICSKIT_WORKBENCH_LOG_DIR" => locked_dir) do
                @test_throws Exception DynamicsKitWorkbench._run_workbench_analysis(payload)
            end
            @test isempty(DynamicsKitWorkbench._get_workbench_active_log())
            @test DynamicsKitWorkbench._run_workbench_analysis(payload).analysis_type == "brute_force"
        finally
            chmod(locked_dir, 0o700)
            DynamicsKitWorkbench._clear_workbench_active_log()
        end
    end

    @testset "Progress of the active run can be read" begin
        log_file = joinpath(_paths.logs, "active.log")
        DynamicsKitWorkbench._append_workbench_log(log_file, "[PHASE] Computing")
        @test DynamicsKitWorkbench._begin_workbench_active_log(log_file)
        try
            response = DynamicsKitWorkbench._workbench_handler(
                HTTP.Request("GET", "/api/runs/active-progress", ["Host" => "localhost:9384"]))
            @test response.status == 200
            @test parse_body(response)["phase"] == "Computing"
        finally
            DynamicsKitWorkbench._clear_workbench_active_log(log_file)
        end
    end

    @testset "Log files do not stay open" begin
        open_files() = length(readdir("/dev/fd"))
        before = open_files()
        for index in 1:40
            DynamicsKitWorkbench._append_workbench_log(joinpath(_paths.logs, "run-$index.log"), "line")
        end
        @test open_files() < before + 20
        @test endswith(read(joinpath(_paths.logs, "run-40.log"), String), "line\n")
    end

    @testset "Lyapunov diagrams start from the configured initial point" begin
        for system_key in ("cuk_converter", "sepic_converter")
            session = DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
                "analysisType" => "lyapunov_diagram",
                "systemKey" => system_key,
                "runConfig" => Dict{String, Any}("lyapunovSteps" => 12, "fileCache" => false),
            ))
            run_config = session.run_config
            config = LyapunovConfig(
                param_min=run_config["paramMin"],
                param_max=run_config["paramMax"],
                param_steps=12,
                param_index=findfirst(==(:Iref), session.system.param_names),
                fixed_params=session.base_params,
                transient=run_config["lyapunovTransient"],
                iterations=run_config["lyapunovIterations"],
            )
            exponents(start) = lyapunov_diagram(session.system, config; initial_point=start).exponents
            computed = session.data["lyapunov_diagram"].exponents
            @test isequal(computed, exponents(Float64.(run_config["initialPoint"])))
            @test !isequal(computed, exponents(zeros(4)))
        end
    end
end
end
