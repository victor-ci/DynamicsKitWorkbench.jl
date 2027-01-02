with_temp_workbench_dirs() do _paths
@testset "Workbench requests" begin
    HTTP = DynamicsKitWorkbench.HTTP
    parse_body(response) = DynamicsKitWorkbench._plain(JSON3.read(String(response.body)))
    json = "Content-Type" => "application/json"

    @testset "Requests from other hosts and origins are refused" begin
        function status(method, path, headers...)
            request = HTTP.Request(method, path, collect(Pair{String, String}, headers), "{}")
            return DynamicsKitWorkbench._workbench_handler(request).status
        end

        for host in ("localhost:9384", "127.0.0.1:9384", "192.168.1.20:9384", "[::1]:9384", "LOCALHOST", "127.0.0.1")
            @test status("GET", "/api/health", "Host" => host) == 200
            @test status("POST", "/api/runs/abort", "Host" => host, "Origin" => "http://$host", json) == 200
        end
        for host in ("example.com", "example.com:9384", "localhost.example.com", "127.0.0.1.example.com", "127.0.0.1@example.com", "lab-pc:9384", "")
            @test status("GET", "/api/health", "Host" => host) == 403
            @test status("GET", "/", "Host" => host) == 403
            @test status("POST", "/api/runs/abort", "Host" => host, "Origin" => "http://$host", json) == 403
        end
        @test status("GET", "/api/health") == 403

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

    @testset "A run finishes when its log cannot be written" begin
        payload = Dict{String, Any}(
            "analysisType" => "brute_force",
            "systemKey" => "henon",
            "runConfig" => Dict{String, Any}("bfSteps" => 3, "bfIterations" => 30, "bfTransient" => 20, "fileCache" => false),
        )
        locked_dir = mkpath(joinpath(_paths.root, "locked-logs"))
        chmod(locked_dir, 0o500)
        try
            for log_dir in (locked_dir, joinpath(locked_dir, "missing"))
                withenv("DYNAMICSKIT_WORKBENCH_LOG_DIR" => log_dir) do
                    session = @test_logs (:warn, r"Cannot write the log file") match_mode=:any (
                        DynamicsKitWorkbench._run_workbench_analysis(payload))
                    @test session.analysis_type == "brute_force"
                end
            end
            @test isempty(DynamicsKitWorkbench._get_workbench_active_log())
        finally
            chmod(locked_dir, 0o700)
            DynamicsKitWorkbench._clear_workbench_active_log()
        end
    end

    @testset "Initial points need one value per state variable" begin
        run(analysis_type, system_key, run_config) = DynamicsKitWorkbench._run_workbench_analysis(Dict{String, Any}(
            "analysisType" => analysis_type,
            "systemKey" => system_key,
            "runConfig" => merge(Dict{String, Any}("fileCache" => false), run_config),
        ))
        for (analysis_type, system_key, run_config) in (
            ("lyapunov_diagram", "vilnius", Dict("initialPoint" => [0.0, 0.1, 0.0, 5.0])),
            ("brute_force", "vilnius", Dict("initialPoint" => [0.0, 0.1])),
            ("brute_force", "henon", Dict("initialPoint" => [0.1])),
            ("bifurcation_map", "vilnius", Dict("mapInitialPoint" => "0, 0.1")),
            ("lyapunov_field", "vilnius", Dict("mapInitialPoint" => [0.0, 0.1])),
        )
            @test_throws "state variables" run(analysis_type, system_key, run_config)
            @test isempty(DynamicsKitWorkbench._get_workbench_active_log())
        end

        small = Dict{String, Any}("bfSteps" => 2, "bfIterations" => 20, "bfTransient" => 10,
            "mapASteps" => 2, "mapBSteps" => 2, "mapIterations" => 20)
        for (analysis_type, system_key, point) in (
            ("brute_force", "henon", "initialPoint" => "0.1, 0.1"),
            ("brute_force", "vilnius", "initialPoint" => "0, 0.1, 0"),
            ("bifurcation_map", "vilnius", "mapInitialPoint" => [0.0, 0.1, 0.0]),
        )
            @test run(analysis_type, system_key, merge(small, Dict(point))).analysis_type == analysis_type
        end
    end

    @testset "A region certificate starts from the given initial point" begin
        spec = DynamicsKitWorkbench._workbench_system_spec("cuk_converter")
        sys, _ = DynamicsKitWorkbench._instantiate_workbench_system("cuk_converter", Dict{String, Any}())
        start(run_config) = DynamicsKitWorkbench._robust_chaos_region_initial_point(sys,
            DynamicsKitWorkbench._merge_workbench_run_config(spec["analysisDefaults"], run_config))
        @test start(Dict{String, Any}("initialPoint" => "1, 2, 3, 4")) == [1.0, 2.0, 3.0, 4.0]
        @test start(Dict{String, Any}()) == spec["analysisDefaults"]["initialPoint"]
    end

    Sys.isunix() && @testset "An export opens no window and leaves plotting usable" begin
        plots = DynamicsKitWorkbench.Plots
        opened = joinpath(_paths.root, "opened")
        fake_window = joinpath(_paths.root, "fake-window")
        write(fake_window, "#!/bin/sh\necho x >> '$opened'\n")
        chmod(fake_window, 0o700)
        plots.closeall()
        withenv("GKS_QT" => fake_window, "GKSwstype" => "gksqt") do
            p = plots.heatmap([1 2; 3 4])
            @test DynamicsKitWorkbench._backend_export_png_bytes(p)[2:4] == b"PNG"
            sleep(1)
            @test !isfile(opened)
            sprint(show, MIME("image/png"), p)
            @test timedwait(() -> isfile(opened), 15) == :ok
        end
        plots.closeall()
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
