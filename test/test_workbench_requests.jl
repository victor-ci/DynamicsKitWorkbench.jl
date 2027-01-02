with_temp_workbench_dirs() do _paths
@testset "Workbench requests" begin
    HTTP = DynamicsKitWorkbench.HTTP
    parse_body(response) = DynamicsKitWorkbench._plain(JSON3.read(String(response.body)))
    json = "Content-Type" => "application/json"

    @testset "Requests from other hosts and origins are refused" begin
        function status(method, path, headers...; configured_host="127.0.0.1")
            request = HTTP.Request(method, path, collect(Pair{String, String}, headers), "{}")
            return DynamicsKitWorkbench._workbench_handler(request; configured_host).status
        end

        for host in ("localhost:9384", "127.0.0.1:9384", "192.168.1.20:9384", "[::1]:9384", "LOCALHOST", "127.0.0.1")
            @test status("GET", "/api/health", "Host" => host) == 200
            @test status("POST", "/api/runs/abort", "Host" => host, "Origin" => "http://$host", json) == 200
        end
        for host in ("example.com", "example.com:9384", "localhost.example.com", "127.0.0.1.example.com", "127.0.0.1@example.com", "")
            @test status("GET", "/api/health", "Host" => host) == 403
            @test status("GET", "/", "Host" => host) == 403
            @test status("POST", "/api/runs/abort", "Host" => host, "Origin" => "http://$host", json) == 403
        end
        @test status("GET", "/api/health") == 403
        @test status("GET", "/api/health", "Host" => "Lab-PC:9384"; configured_host="lab-pc") == 200

        own = "Host" => "localhost:9384"
        for origin in ("http://example.com", "null", "", "http://localhost:3000", "https://localhost:9384", "http://127.0.0.1:9384")
            @test status("GET", "/api/health", own, "Origin" => origin) == 403
            @test status("POST", "/api/runs/abort", own, "Origin" => origin, json) == 403
        end

        @test status("POST", "/api/runs/abort", own, json) == 200
        @test status("POST", "/api/runs/abort", own, "Content-Type" => "Application/JSON; charset=utf-8") == 200
        for content_type in ("application/x-www-form-urlencoded", "multipart/form-data; boundary=x", "text/plain", "text/plain; application/json")
            @test status("POST", "/api/runs/abort", own, "Content-Type" => content_type) == 403
        end
        @test status("POST", "/api/runs/abort", own) == 403
        @test status("GET", "/api/health", own, "Origin" => "http://localhost:9384", "Origin" => "http://example.com") == 403
        for method in ("PUT", "DELETE", "OPTIONS")
            @test status(method, "/api/runs/abort", own) == 403
            @test status(method, "/api/runs/abort", own, "Origin" => "http://example.com", json) == 403
        end
    end

    @testset "Other pages cannot embed the workbench" begin
        page = DynamicsKitWorkbench._workbench_handler(HTTP.Request("GET", "/", ["Host" => "localhost:9384"]))
        @test page.status == 200
        @test HTTP.header(page, "Content-Security-Policy") == "frame-ancestors 'none'"
    end

    @testset "Running server applies the request rules" begin
        socket_port, socket = HTTP.Sockets.listenany(HTTP.Sockets.localhost, 20000)
        close(socket)
        server = launch_workbench(; port=Int(socket_port), open_browser=false)
        try
            url = "http://127.0.0.1:$(socket_port)"
            get_status(path, headers...) = HTTP.get(url * path, collect(headers); status_exception=false, retry=false).status
            @test get_status("/") == 200
            @test get_status("/api/health") == 200
            @test get_status("/api/health", "Host" => "localhost:5173", "Origin" => "http://localhost:5173") == 200
            @test get_status("/api/health", "Host" => "example.com") == 403
            @test get_status("/api/health", "Origin" => "http://example.com") == 403

            abort = HTTP.post(url * "/api/runs/abort", [json, "Origin" => url], "{}"; status_exception=false, retry=false)
            @test abort.status == 200

            upload = JSON3.write(Dict("files" => [Dict("name" => "model.jl", "content" => "")]))
            response = HTTP.post(url * "/api/systems/import-upload", ["Content-Type" => "text/plain"], upload;
                status_exception=false, retry=false)
            @test response.status == 403
        finally
            close(server)
        end
    end

    @testset "Saving takes a name and loading returns the system options" begin
        session = DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "systemOptions" => Dict{String, Any}("b" => 0.2),
            "runConfig" => Dict{String, Any}(
                "paramMin" => 1.0,
                "paramMax" => 1.02,
                "bfSteps" => 3,
                "bfIterations" => 30,
                "bfTransient" => 20,
                "fileCache" => false,
            ),
        ))
        lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            DynamicsKitWorkbench._WORKBENCH_SESSIONS[session.id] = session
        end
        post(path, payload) = DynamicsKitWorkbench._workbench_handler(
            HTTP.Request("POST", path, ["Host" => "localhost:9384", json], JSON3.write(payload)))

        elsewhere = joinpath(_paths.root, "elsewhere.jld2")
        @test post("/api/runs/$(session.id)/save", Dict("filePath" => elsewhere)).status != 200
        saved = post("/api/runs/$(session.id)/save", Dict("name" => "options", "filePath" => elsewhere))
        @test saved.status == 200
        @test !isfile(elsewhere)

        saved_file = parse_body(saved)["session"]["savedFile"]
        @test dirname(saved_file) == DynamicsKitWorkbench._workbench_session_dir()
        loaded = parse_body(post("/api/sessions/load", Dict("filePath" => saved_file)))["session"]
        @test loaded["systemOptions"]["b"] == 0.2
    end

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
