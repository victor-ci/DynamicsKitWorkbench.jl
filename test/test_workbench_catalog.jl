using JSON3

@testset "Workbench catalog and pure helpers" begin
    @testset "Analysis catalog" begin
        analyses = DynamicsKitWorkbench._workbench_analysis_specs()
        ids = [item["id"] for item in analyses]
        @test "continuation" in ids
        @test "atlas" in ids
        @test "lyapunov_diagram" in ids
        @test "lyapunov_field" in ids
        @test "codim2_curves" in ids
        @test "power_spectrum" in ids
        atlas_spec = only(filter(item -> item["id"] == "atlas", analyses))
        @test atlas_spec["supportsRefinement"] == true
        @test atlas_spec["capabilities"]["plotKind"] == "overlay"
        @test atlas_spec["capabilities"]["producesBranches"] == true
        @test Set(atlas_spec["capabilities"]["viewToggles"]) == Set(["atlasWindows", "atlasGaps", "atlasSeedPoints"])
        map_spec = only(filter(item -> item["id"] == "bifurcation_map", analyses))
        @test map_spec["capabilities"]["supportsSlice"] == true
        @test all(haskey(item, "capabilities") for item in analyses)

        schema = DynamicsKitWorkbench._workbench_analysis_option_schema()
        schema_keys = Set(String(item["key"]) for item in schema)
        @test "bifurcationParam" in schema_keys
        @test "lyapunovSteps" in schema_keys
        @test "codim2Periods" in schema_keys
        @test "mapSeedMode" in schema_keys
        @test "spectrumParamValues" in schema_keys
        @test "fileCache" in schema_keys
        calibration_keys = Set([
            "atlasReconCalibration",
            "atlasReconCalibrationMinSeparation",
            "atlasReconCalibrationMaxPeriodicAnchors",
            "atlasReconCalibrationMaxAperiodicAnchors",
            "atlasReconCalibrationTransientMultiplier",
            "atlasReconCalibrationNewtonTol",
        ])
        @test calibration_keys ⊆ schema_keys
        cal_newton = only(filter(item -> item["key"] == "atlasReconCalibrationNewtonTol", schema))
        @test cal_newton["dependsOn"]["key"] == "atlasReconCalibration"
        @test cal_newton["dependsOn"]["equals"] == "auto"
        map_neighbor = only(filter(item -> item["key"] == "mapNeighborTransient", schema))
        @test map_neighbor["dependsOn"]["equals"] == "neighbor_accelerated"

        # The server is decomposed across src/server/*.jl; scan them all for run_config key reads.
        server_dir = joinpath(@__DIR__, "..", "src", "server")
        workbench_source = join((read(joinpath(server_dir, f), String) for f in readdir(server_dir) if endswith(f, ".jl")), "\n")
        referenced_keys = Set(String(match.captures[1]) for match in eachmatch(r"get\(run_config, \"([^\"]+)\"", workbench_source))
        @test referenced_keys ⊆ schema_keys

        @test all(haskey(item, "doc") && !isempty(strip(String(item["doc"]))) for item in schema)

        advanced_schema = filter(item -> get(item, "advanced", false) == true, schema)
        @test !isempty(advanced_schema)
        @test all(haskey(item, "appliesTo") for item in advanced_schema)
        @test all(haskey(item, "group") for item in advanced_schema)
        @test all(haskey(item, "fieldId") for item in advanced_schema)
        @test all(haskey(item, "inputId") for item in advanced_schema)
        @test all(haskey(item, "default") || haskey(item, "defaultByKind") for item in advanced_schema)

    end

    @testset "Compute backend schema and capabilities" begin
        schema = DynamicsKitWorkbench._workbench_analysis_option_schema()
        compute_backend_items = filter(item -> item["key"] == "computeBackend", schema)
        @test length(compute_backend_items) == 2

        map_basins_item = only(filter(item -> "bifurcation_map" in item["appliesTo"], compute_backend_items))
        @test "bifurcation_map" in map_basins_item["appliesTo"]
        @test "basins" in map_basins_item["appliesTo"]
        @test !("lyapunov_field" in map_basins_item["appliesTo"])
        @test !haskey(map_basins_item, "systemKinds")
        @test map_basins_item["type"] == "select"
        @test map_basins_item["advanced"] == true
        @test map_basins_item["default"] == "cpu"

        lyapunov_item = only(filter(item -> "lyapunov_field" in item["appliesTo"], compute_backend_items))
        @test lyapunov_item["systemKinds"] == ["continuous", "discrete"]
        @test lyapunov_item["type"] == "select"
        @test lyapunov_item["advanced"] == true
        @test lyapunov_item["default"] == "cpu"

        # codim2_curves shares the map runner internally but never exposes the control:
        # GPU is offered only for analyses whose implementation is actually GPU-capable.
        @test !any(item -> "codim2_curves" in get(item, "appliesTo", String[]), compute_backend_items)

        # options is generated from `available_gpu_backends()`; on a CPU-only test session it is
        # exactly cpu + auto, never a vendor whose extension is not loaded.
        options = DynamicsKitWorkbench._workbench_compute_backend_options()
        option_values = [opt["value"] for opt in options]
        @test option_values[1:2] == ["cpu", "auto"]
        @test Set(option_values[3:end]) == Set(String.(available_gpu_backends()))
        @test !("metal" in option_values)

        for item in compute_backend_items
            @test item["options"] == options
        end

        caps = DynamicsKitWorkbench._workbench_compute_capabilities()
        @test caps["availableGpuBackends"] == String.(available_gpu_backends())
        @test caps["gpuAvailable"] == !isempty(available_gpu_backends())

        # This CI/dev session never has a real GPU vendor loaded.
        @test isempty(available_gpu_backends())
        @test caps["gpuAvailable"] == false
        @test caps["availableGpuBackends"] == String[]

        analyses = DynamicsKitWorkbench._workbench_analysis_specs()
        for id in ("bifurcation_map", "basins", "lyapunov_field")
            spec = only(filter(item -> item["id"] == id, analyses))
            @test spec["capabilities"]["gpuCapable"] == true
        end

        response = DynamicsKitWorkbench._api_handler(DynamicsKitWorkbench.HTTP.Request("GET", "/api/analyses"))
        body = JSON3.read(String(response.body))
        @test haskey(body, :computeCapabilities)
        @test body.computeCapabilities.gpuAvailable == false
        @test collect(body.computeCapabilities.availableGpuBackends) == String[]

        # `_workbench_compute_backend_applies` mirrors the client's `optionDescriptorApplies`
        # against the schema descriptors; continuous Lyapunov GPU appears only when the loaded
        # DynamicsKit supports the variational method.
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("bifurcation_map", "continuous")
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("bifurcation_map", "discrete")
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("basins", "continuous")
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("basins", "discrete")
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("lyapunov_field", "discrete")
        @test DynamicsKitWorkbench._workbench_compute_backend_applies("lyapunov_field", "continuous")
        @test !DynamicsKitWorkbench._workbench_compute_backend_applies("codim2_curves", "discrete")
        @test !DynamicsKitWorkbench._workbench_compute_backend_applies("codim2_curves", "continuous")
        @test !DynamicsKitWorkbench._workbench_compute_backend_applies("atlas", "continuous")
        @test !DynamicsKitWorkbench._workbench_compute_backend_applies("continuation", "discrete")

        # `_workbench_normalize_compute_backend` strips a leftover explicit vendor pick back to the
        # schema default wherever the (analysis, systemKind) pair never offers the field, and leaves
        # an applicable request untouched — the general mechanism that replaced the analysis-specific
        # "force cpu" workaround `_run_codim2_analysis` used to need.
        eligible = DynamicsKitWorkbench._workbench_normalize_compute_backend(
            "bifurcation_map", "discrete", Dict{String, Any}("computeBackend" => "cuda"))
        @test eligible["computeBackend"] == "cuda"
        ineligible = DynamicsKitWorkbench._workbench_normalize_compute_backend(
            "atlas", "continuous", Dict{String, Any}("computeBackend" => "cuda", "threaded" => true))
        @test ineligible["computeBackend"] == "cpu"
        @test ineligible["threaded"] == true   # unrelated keys pass through untouched
        continuous_lyapunov = DynamicsKitWorkbench._workbench_normalize_compute_backend(
            "lyapunov_field", "continuous", Dict{String, Any}("computeBackend" => "cuda"))
        @test continuous_lyapunov["computeBackend"] == "cuda"
        # A run config with no computeBackend key at all is returned unchanged (no key introduced).
        no_key = Dict{String, Any}("threaded" => false)
        @test !haskey(DynamicsKitWorkbench._workbench_normalize_compute_backend("atlas", "continuous", no_key), "computeBackend")
    end

    @testset "Extended support normalization" begin
        specs = [Dict{String, Any}(
            "id" => "mock",
            "kind" => "continuous",
            "supportedAnalyses" => ["Atlas", "atlas", " continuation ", "bifurcation_map"],
            "analysisDefaults" => Dict("analysisParams" => Dict("a" => 1.0, "b" => 2.0)),
        )]
        DynamicsKitWorkbench._apply_workbench_extended_analysis_support!(specs)
        supported = specs[1]["supportedAnalyses"]
        @test supported == unique(supported)
        @test "atlas" in supported
        @test "continuation" in supported
        @test "lyapunov_field" in supported
        @test "codim2_curves" in supported
        @test "power_spectrum" in supported
    end

    @testset "System catalog" begin
        specs = DynamicsKitWorkbench._workbench_system_specs()
        ids = [spec["id"] for spec in specs]
        @test "vilnius" in ids
        @test "henon" in ids
        @test "buck" in ids
        @test "buck_voltage_mode" in ids
        @test "boost_converter" in ids
        @test "cuk_converter" in ids
        @test "sepic_converter" in ids
        @test "colpitts_simple" in ids
        @test "colpitts_exponential" in ids
        @test "colpitts_dynamic_beta" in ids
        @test "ikeda" in ids
        @test "rossler" in ids
        @test "memristive_diode_bridge" in ids
        @test !("vilnius_paper" in ids)

        kinds = Dict(spec["id"] => spec["kind"] for spec in specs)
        @test kinds["vilnius"] == "continuous"
        @test kinds["henon"] == "discrete"
        @test kinds["buck"] == "discrete"
        @test kinds["buck_voltage_mode"] == "discrete"
        @test kinds["boost_converter"] == "discrete"
        @test kinds["cuk_converter"] == "discrete"
        @test kinds["sepic_converter"] == "discrete"
        @test kinds["colpitts_simple"] == "continuous"
        @test kinds["colpitts_exponential"] == "continuous"
        @test kinds["colpitts_dynamic_beta"] == "continuous"
        @test kinds["ikeda"] == "discrete"
        @test kinds["rossler"] == "continuous"
        @test kinds["memristive_diode_bridge"] == "continuous"

        threaded_defaults = Dict(spec["id"] => get(spec["analysisDefaults"], "threaded", nothing) for spec in specs)
        @test all(value isa Bool for value in values(threaded_defaults))
        @test all(haskey(spec["analysisDefaults"], "fileCache") == false for spec in specs)

        preset_counts = Dict(spec["id"] => length(get(spec, "analysisPresets", Any[])) for spec in specs)
        @test preset_counts["henon"] >= 1
        @test preset_counts["vilnius"] >= 1
        @test preset_counts["colpitts_simple"] >= 4
        @test preset_counts["colpitts_exponential"] >= 4
        @test preset_counts["colpitts_dynamic_beta"] >= 2

        simple_spec = only(filter(spec -> spec["id"] == "colpitts_simple", specs))
        simple_defaults = simple_spec["analysisDefaults"]
        @test simple_defaults["analysisParams"]["beta"] == 120.0
        @test simple_defaults["paramMin"] == 100.0
        @test simple_defaults["paramMax"] == 135.0
        @test simple_defaults["periods"] == [1]
        @test simple_defaults["searchMin"] == [4.6, -0.95]
        @test simple_defaults["searchMax"] == [5.8, -0.4]

        exponential_spec = only(filter(spec -> spec["id"] == "colpitts_exponential", specs))
        exponential_defaults = exponential_spec["analysisDefaults"]
        @test exponential_defaults["bifurcationParam"] == "V1"
        @test exponential_defaults["linkedBifurcationParams"] == ["V2"]
        @test exponential_defaults["paramMax"] == 1.97
        @test exponential_defaults["periods"] == [1, 2, 4]
        @test exponential_defaults["skeletonParams"] == [1.5, 1.85]
        @test exponential_defaults["highPeriodSkeletons"] == [1.95]
        @test exponential_defaults["searchMin"] == [2.0, -0.82]
        @test exponential_defaults["searchMax"] == [2.8, -0.70]

        dynamic_spec = only(filter(spec -> spec["id"] == "colpitts_dynamic_beta", specs))
        dynamic_defaults = dynamic_spec["analysisDefaults"]
        @test dynamic_defaults["bifurcationParam"] == "V1"
        @test dynamic_defaults["linkedBifurcationParams"] == ["V2"]
        @test dynamic_defaults["paramMax"] == 1.97
        @test dynamic_defaults["periods"] == [1, 2, 4]
        @test dynamic_defaults["skeletonParams"] == [1.5, 1.85]
        @test dynamic_defaults["highPeriodSkeletons"] == [1.95]
        @test dynamic_defaults["searchMin"] == [2.0, -0.82]
        @test dynamic_defaults["searchMax"] == [2.8, -0.70]

        exponential_preset_ids = Set(item["id"] for item in get(exponential_spec, "analysisPresets", Any[]))
        @test "colpitts_exponential-continuation-article" in exponential_preset_ids
        @test "colpitts_exponential-atlas-voltage-window" in exponential_preset_ids
        @test "colpitts_exponential-map-beta-cequal-article" in exponential_preset_ids

        dynamic_preset_ids = Set(item["id"] for item in get(dynamic_spec, "analysisPresets", Any[]))
        @test "colpitts_dynamic_beta-continuation-article" in dynamic_preset_ids

        vilnius_spec = only(filter(spec -> spec["id"] == "vilnius", specs))
        vilnius_preset_ids = Set(item["id"] for item in get(vilnius_spec, "analysisPresets", Any[]))
        @test "vilnius-atlas-period1-window" in vilnius_preset_ids

        henon_spec = only(filter(spec -> spec["id"] == "henon", specs))
        henon_preset_ids = Set(item["id"] for item in get(henon_spec, "analysisPresets", Any[]))
        @test "henon-atlas-low-period" in henon_preset_ids

        simple_preset_ids = Set(item["id"] for item in get(simple_spec, "analysisPresets", Any[]))
        @test "colpitts_simple-atlas-beta-window" in simple_preset_ids
        @test "colpitts_simple-map-beta-cequal-article" in simple_preset_ids
        @test "colpitts_simple-phase-document" in simple_preset_ids

        simple_constructor_option_names = Set(item["name"] for item in get(simple_spec, "constructorOptions", Any[]))
        @test "V3" in simple_constructor_option_names
        @test "R1" in simple_constructor_option_names
        @test "RON" in simple_constructor_option_names

        dynamic_constructor_option_names = Set(item["name"] for item in get(dynamic_spec, "constructorOptions", Any[]))
        @test "beta_a" in dynamic_constructor_option_names
        @test "beta_floor" in dynamic_constructor_option_names

        supports = Dict(spec["id"] => Set(get(spec, "supportedAnalyses", String[])) for spec in specs)
        @test !("overlay" in supports["colpitts_simple"])
        @test "continuation" in supports["colpitts_simple"]
        @test "phase_portrait" in supports["colpitts_simple"]
        @test "atlas" in supports["henon"]
        @test "lyapunov_diagram" in supports["henon"]
        @test "lyapunov_field" in supports["henon"]
        @test "codim2_curves" in supports["henon"]
        @test "atlas" in supports["colpitts_simple"]
        @test "continuation" in supports["colpitts_dynamic_beta"]
        @test "phase_portrait" in supports["colpitts_dynamic_beta"]
        @test "power_spectrum" in supports["rossler"]
        @test !any("overlay" in s for s in values(supports))

        # Hénon now exposes b as a second parameter, enabling the (a, b) 2D map.
        @test "bifurcation_map" in supports["henon"]

        # Every built-in system must ship at least one preset for every analysis
        # method it advertises, so the preset picker is never empty for a
        # supported analysis. Derived-only analyses (entryPoint == "derived") are
        # exempt because they are staged contextually rather than through the picker.
        all_specs = DynamicsKitWorkbench._workbench_analysis_specs()
        derived_only_ids = Set(item["id"] for item in all_specs if get(item, "entryPoint", "") == "derived")
        for spec in specs
            preset_types = Set(item["analysisType"] for item in get(spec, "analysisPresets", Any[]))
            for analysis in get(spec, "supportedAnalyses", String[])
                analysis in derived_only_ids && continue
                @test analysis in preset_types
            end
        end

        @testset "Schema-derived defaults and payload sanitization" begin
            henon_spec = DynamicsKitWorkbench._workbench_system_spec("henon")
            @test henon_spec["analysisDefaults"]["bfSteps"] == 160
            normalized_henon = DynamicsKitWorkbench._normalize_workbench_system_spec(henon_spec)
            @test normalized_henon["analysisDefaults"]["atlasCoverageThreshold"] == 0.75

            sanitized = DynamicsKitWorkbench._sanitize_workbench_run_config(
                henon_spec,
                Dict(
                    "bfSteps" => 42,
                    "fileCache" => false,
                    "analysisParams" => Dict("a" => 1.1),
                    "totallyUnknown" => 99,
                ),
            )
            @test sanitized["bfSteps"] == 42
            @test sanitized["fileCache"] == false
            @test sanitized["analysisParams"]["a"] == 1.1
            @test !haskey(sanitized, "totallyUnknown")
        end

        # Ikeda — discrete map, supports every discrete-map analysis incl. basins/2D map.
        ikeda_spec = only(filter(spec -> spec["id"] == "ikeda", specs))
        ikeda_preset_ids = Set(item["id"] for item in get(ikeda_spec, "analysisPresets", Any[]))
        for required in [
            "ikeda-continuation-period1",
            "ikeda-atlas-period1-window",
            "ikeda-bf-cascade",
            "ikeda-skeleton-multi",
            "ikeda-basins-multistable",
            "ikeda-map-u-b"
        ]
            @test required in ikeda_preset_ids
        end
        ikeda_preset_types = Set(item["analysisType"] for item in get(ikeda_spec, "analysisPresets", Any[]))
        for required in ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"]
            @test required in ikeda_preset_types
            @test required in supports["ikeda"]
        end
        @test !("overlay" in ikeda_preset_types)
        ikeda_defaults = ikeda_spec["analysisDefaults"]
        @test ikeda_defaults["bifurcationParam"] == "u"
        @test ikeda_defaults["analysisParams"]["a"] == 0.4
        @test ikeda_defaults["analysisParams"]["b"] == 6.0
        @test ikeda_defaults["mapAParam"] == "u"
        @test ikeda_defaults["mapBParam"] == "b"

        # Rössler — continuous ODE, supports every continuous analysis incl. phase_portrait.
        rossler_spec = only(filter(spec -> spec["id"] == "rossler", specs))
        rossler_preset_ids = Set(item["id"] for item in get(rossler_spec, "analysisPresets", Any[]))
        for required in [
            "rossler-continuation-period1",
            "rossler-atlas-period1-window",
            "rossler-bf-cascade",
            "rossler-skeleton-stable-p1",
            "rossler-phase-canonical",
            "rossler-map-c-a"
        ]
            @test required in rossler_preset_ids
        end
        rossler_preset_types = Set(item["analysisType"] for item in get(rossler_spec, "analysisPresets", Any[]))
        for required in ["continuation", "atlas", "brute_force", "skeleton", "phase_portrait", "bifurcation_map"]
            @test required in rossler_preset_types
            @test required in supports["rossler"]
        end
        @test !("overlay" in rossler_preset_types)
        rossler_defaults = rossler_spec["analysisDefaults"]
        @test rossler_defaults["bifurcationParam"] == "c"
        @test rossler_defaults["analysisParams"]["a"] == 0.2
        @test rossler_defaults["analysisParams"]["b"] == 0.2
        @test rossler_defaults["analysisParams"]["c"] == 5.7
        @test rossler_defaults["mapAParam"] == "c"
        @test rossler_defaults["mapBParam"] == "a"

        # Voltage-mode buck — discrete map; gain is the bifurcation parameter.
        buck_vm_spec = only(filter(spec -> spec["id"] == "buck_voltage_mode", specs))
        buck_vm_preset_ids = Set(item["id"] for item in get(buck_vm_spec, "analysisPresets", Any[]))
        for required in [
            "buck_vm-atlas-period1-window",
            "buck_vm-continuation-period1",
            "buck_vm-bf-neimark-sacker",
            "buck_vm-skeleton-period1",
            "buck_vm-basins-multistable",
            "buck_vm-map-gain-E"
        ]
            @test required in buck_vm_preset_ids
        end
        buck_vm_preset_types = Set(item["analysisType"] for item in get(buck_vm_spec, "analysisPresets", Any[]))
        for required in ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map"]
            @test required in buck_vm_preset_types
            @test required in supports["buck_voltage_mode"]
        end
        @test !("overlay" in buck_vm_preset_types)
        @test !("phase_portrait" in supports["buck_voltage_mode"])  # discrete map
        buck_vm_defaults = buck_vm_spec["analysisDefaults"]
        @test buck_vm_defaults["bifurcationParam"] == "gain"
        @test buck_vm_defaults["analysisParams"]["E"] == 24.0
        @test buck_vm_defaults["analysisParams"]["Vref"] == 11.3
        @test buck_vm_defaults["mapAParam"] == "gain"
        @test buck_vm_defaults["mapBParam"] == "E"
        # Brute-force / atlas presets must keep a large transient (slow convergence
        # near the Neimark–Sacker bifurcation) and never retain zero points.
        buck_vm_bf = only(filter(item -> item["id"] == "buck_vm-bf-neimark-sacker", get(buck_vm_spec, "analysisPresets", Any[])))
        @test buck_vm_bf["runConfig"]["bfTransient"] >= 2000
        @test buck_vm_bf["runConfig"]["bfIterations"] > buck_vm_bf["runConfig"]["bfTransient"]
        buck_vm_atlas = only(filter(item -> item["id"] == "buck_vm-atlas-period1-window", get(buck_vm_spec, "analysisPresets", Any[])))
        @test buck_vm_atlas["runConfig"]["bfIterations"] > buck_vm_atlas["runConfig"]["bfTransient"]

        # Peak-current boost — discrete map; Iref is the bifurcation parameter.
        # Monostable cascade, so basins is intentionally NOT offered.
        boost_spec = only(filter(spec -> spec["id"] == "boost_converter", specs))
        boost_preset_ids = Set(item["id"] for item in get(boost_spec, "analysisPresets", Any[]))
        for required in [
            "boost-atlas-pd-cascade",
            "boost-continuation-period1",
            "boost-bf-pd-cascade",
            "boost-skeleton-period1",
            "boost-map-iref-sc"
        ]
            @test required in boost_preset_ids
        end
        boost_preset_types = Set(item["analysisType"] for item in get(boost_spec, "analysisPresets", Any[]))
        for required in ["continuation", "atlas", "brute_force", "skeleton", "bifurcation_map"]
            @test required in boost_preset_types
            @test required in supports["boost_converter"]
        end
        @test !("basins" in boost_preset_types)               # monostable cascade
        @test !("basins" in supports["boost_converter"])      # deliberately filtered out
        @test !("phase_portrait" in supports["boost_converter"])  # discrete map
        boost_defaults = boost_spec["analysisDefaults"]
        @test boost_defaults["bifurcationParam"] == "Iref"
        @test boost_defaults["analysisParams"]["E"] == 10.0
        @test boost_defaults["analysisParams"]["R"] == 20.0
        @test boost_defaults["mapAParam"] == "Iref"
        @test boost_defaults["mapBParam"] == "Sc"
        boost_bf = only(filter(item -> item["id"] == "boost-bf-pd-cascade", get(boost_spec, "analysisPresets", Any[])))
        @test boost_bf["runConfig"]["bfIterations"] > boost_bf["runConfig"]["bfTransient"]
        boost_atlas = only(filter(item -> item["id"] == "boost-atlas-pd-cascade", get(boost_spec, "analysisPresets", Any[])))
        @test boost_atlas["runConfig"]["bfIterations"] > boost_atlas["runConfig"]["bfTransient"]

        for (id, expected_iref, expected_vin, expected_r) in (
            ("cuk_converter", 3.0, 15.0, 10.0),
            ("sepic_converter", 5.25, 24.0, 10.0),
        )
            spec = only(filter(spec -> spec["id"] == id, specs))
            preset_ids = [item["id"] for item in get(spec, "analysisPresets", Any[])]
            @test length(preset_ids) == length(unique(preset_ids))
            for required in [
                "$(id)-atlas-flip",
                "$(id)-continuation-period1",
                "$(id)-bf-iref",
                "$(id)-skeleton-period1",
                "$(id)-map-iref-r",
            ]
                @test required in preset_ids
            end
            preset_types = Set(item["analysisType"] for item in get(spec, "analysisPresets", Any[]))
            for required in ["continuation", "atlas", "brute_force", "skeleton", "bifurcation_map"]
                @test required in preset_types
                @test required in supports[id]
            end
            @test "robust_chaos_region" in supports[id]
            @test "lyapunov_field" in supports[id]
            defaults = spec["analysisDefaults"]
            @test defaults["bifurcationParam"] == "Iref"
            @test defaults["analysisParams"]["Iref"] == expected_iref
            @test defaults["analysisParams"]["Vin"] == expected_vin
            @test defaults["analysisParams"]["R"] == expected_r
            @test defaults["mapAParam"] == "Iref"
            @test defaults["mapBParam"] == "R"
            @test defaults["basinsXIndex"] == 1
            @test defaults["basinsYIndex"] == 2
            @test length(defaults["basinsIcTemplate"]) == 4
            option_names = Set(item["name"] for item in get(spec, "constructorOptions", Any[]))
            @test Set(["Vin", "L1", "L2", "rL1", "rL2", "C1", "C2", "R", "T"]) ⊆ option_names

            sys_default, resolved_default = DynamicsKitWorkbench._instantiate_workbench_system(id, Dict{String, Any}())
            @test sys_default isa DiscreteMap
            @test sys_default.dim == 4
            @test resolved_default["Vin"] == expected_vin
            sys_custom, resolved_custom = DynamicsKitWorkbench._instantiate_workbench_system(
                id, Dict{String, Any}("R" => expected_r + 1.0))
            @test sys_custom isa DiscreteMap
            @test sys_custom.dim == 4
            @test resolved_custom["R"] == expected_r + 1.0
        end

        # Memristive diode bridge — continuous 3D; a is the bifurcation parameter.
        # Multistable (Xu et al. Fig. 8), so it is the first *continuous* system to
        # offer basins (initial-condition grid + Poincaré period classification).
        mdb_spec = only(filter(spec -> spec["id"] == "memristive_diode_bridge", specs))
        mdb_preset_ids = Set(item["id"] for item in get(mdb_spec, "analysisPresets", Any[]))
        for required in [
            "mdb-atlas-period-windows",
            "mdb-continuation-period1",
            "mdb-bf-a-route",
            "mdb-skeleton-period1",
            "mdb-phase-chaotic",
            "mdb-basins-multistable",
            "mdb-map-a-k",
            "mdb-map-a-k-neighbor-preview"
        ]
            @test required in mdb_preset_ids
        end
        mdb_preset_types = Set(item["analysisType"] for item in get(mdb_spec, "analysisPresets", Any[]))
        for required in ["continuation", "atlas", "brute_force", "skeleton", "phase_portrait", "basins", "bifurcation_map"]
            @test required in mdb_preset_types
            @test required in supports["memristive_diode_bridge"]
        end
        mdb_defaults = mdb_spec["analysisDefaults"]
        @test mdb_defaults["bifurcationParam"] == "a"
        @test mdb_defaults["analysisParams"]["c"] == 6.02e-6
        @test mdb_defaults["analysisParams"]["k"] == 0.05
        @test mdb_defaults["mapAParam"] == "a"
        @test mdb_defaults["mapBParam"] == "k"
        # Stiff system: presets must use the stiff-aware auto solver, not tsit5.
        mdb_phase = only(filter(item -> item["id"] == "mdb-phase-chaotic", get(mdb_spec, "analysisPresets", Any[])))
        @test mdb_phase["runConfig"]["solver"] == "auto"
        mdb_bf = only(filter(item -> item["id"] == "mdb-bf-a-route", get(mdb_spec, "analysisPresets", Any[])))
        @test mdb_bf["runConfig"]["solver"] == "auto"
        mdb_neighbor_preview = only(filter(item -> item["id"] == "mdb-map-a-k-neighbor-preview", get(mdb_spec, "analysisPresets", Any[])))
        @test mdb_neighbor_preview["runConfig"]["mapSeedMode"] == "neighbor_accelerated"
        @test mdb_neighbor_preview["runConfig"]["mapNeighborTransient"] == 10
        @test mdb_neighbor_preview["runConfig"]["mapNeighborTileSizeA"] == 4
        @test mdb_neighbor_preview["runConfig"]["mapNeighborTileSizeB"] == 4
    end

    @testset "Imported custom model manifests and catalogs" begin
        imported_ids = String[]
        mktempdir() do dir
            error_message(f) = try
                f()
                nothing
            catch err
                sprint(showerror, err)
            end

            model_dir = joinpath(dir, "oscillator")
            mkpath(model_dir)
            model_path = joinpath(model_dir, "model.jl")
            write(model_path, """
function demo_custom_model(; damping::Float64=0.2)
    f! = function(du, u, p, t)
        x, y = u
        a = p[1]
        b = length(p) >= 2 ? p[2] : 0.4
        d = length(p) >= 3 ? p[3] : damping
        du[1] = y
        du[2] = -a * x - b * y + d * (1 - x^2) * y
        nothing
    end
    section = PoincareSection(
        (u, t, integrator) -> u[2];
        direction=:up,
        projection=[1],
        template=[0.0, 0.0]
    )
    ContinuousODE(
        f!, 2, section, [:a, :b, :d], "Demo custom oscillator";
        tspan_hint=20.0,
        default_initial_state=[0.1, 0.0],
        default_params=[1.2, 0.4, damping]
    )
end
""")

            manifest_path = joinpath(model_dir, "model.json")
            write(manifest_path, JSON3.write(Dict(
                "id" => "demo-custom",
                "label" => "Demo custom oscillator",
                "description" => "Manifest-backed continuous custom model.",
                "sourceFile" => "model.jl",
                "constructorName" => "demo_custom_model",
                "constructorKwargs" => Dict("damping" => 0.2),
                "parameterDocs" => Dict(
                    "a" => "Primary stiffness-like parameter.",
                    "b" => "Linear damping coefficient.",
                    "d" => "Nonlinear van der Pol term."
                ),
                "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "bifurcation_map"],
                "analysisDefaults" => Dict(
                    "analysisParams" => Dict("a" => 1.2, "b" => 0.4, "d" => 0.2),
                    "bifurcationParam" => "a",
                    "paramMin" => 0.8,
                    "paramMax" => 1.6,
                    "bfSteps" => 64,
                    "solver" => "tsit5",
                    "mapAParam" => "a",
                    "mapBParam" => "b"
                ),
                "analysisPresets" => [
                    Dict(
                        "id" => "demo-custom-continuation",
                        "label" => "Continuation: damping sweep",
                        "description" => "Seed continuation from the default a window.",
                        "analysisType" => "continuation",
                        "runConfig" => Dict(
                            "periods" => [1],
                            "skeletonParams" => [1.1]
                        )
                    )
                ]
            )))

            imported = DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => manifest_path))
            @test imported["importedCount"] == 1
            @test imported["skippedCount"] == 0
            @test isempty(imported["errors"])
            @test length(imported["systems"]) == 1
            spec = only(imported["systems"])
            push!(imported_ids, spec["id"])
            @test spec["id"] == "imported:demo-custom"
            @test spec["label"] == "Demo custom oscillator"
            @test spec["analysisDefaults"]["analysisParams"]["a"] == 1.2
            @test spec["analysisDefaults"]["analysisParams"]["d"] == 0.2
            @test spec["analysisDefaults"]["bfSteps"] == 64
            @test spec["analysisDefaults"]["solver"] == "tsit5"
            @test spec["parameterDocs"]["d"] == "Nonlinear van der Pol term."
            @test spec["importSource"]["manifestPath"] == manifest_path
            @test "continuation" in spec["supportedAnalyses"]
            @test "phase_portrait" in spec["supportedAnalyses"]
            @test "lyapunov_diagram" in spec["supportedAnalyses"]
            preset_ids = Set(item["id"] for item in get(spec, "analysisPresets", Any[]))
            @test "demo-custom-continuation" in preset_ids

            lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
                delete!(DynamicsKitWorkbench._WORKBENCH_IMPORTED_SPECS, spec["id"])
            end
            reloaded = DynamicsKitWorkbench._ensure_imported_spec(spec["importSource"])
            @test reloaded["label"] == spec["label"]

            second_dir = joinpath(dir, "variant")
            mkpath(second_dir)
            second_manifest = joinpath(second_dir, "variant.model.json")
            write(second_manifest, JSON3.write(Dict(
                "id" => "demo-custom-variant",
                "label" => "Demo custom oscillator variant",
                "description" => "Second manifest entry for folder imports.",
                "sourceFile" => joinpath("..", "oscillator", "model.jl"),
                "constructorName" => "demo_custom_model",
                "analysisDefaults" => Dict(
                    "analysisParams" => Dict("a" => 1.35, "b" => 0.5, "d" => 0.25),
                    "bifurcationParam" => "b",
                    "paramMin" => 0.2,
                    "paramMax" => 0.8
                )
            )))

            catalog_result = DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => dir))
            catalog_specs = catalog_result["systems"]
            catalog_ids = Set(item["id"] for item in catalog_specs)
            append!(imported_ids, collect(catalog_ids))
            @test catalog_result["importedCount"] == 2
            @test catalog_result["skippedCount"] == 0
            @test isempty(catalog_result["errors"])
            @test length(catalog_specs) == 2
            @test "imported:demo-custom" in catalog_ids
            @test "imported:demo-custom-variant" in catalog_ids

            skipped_dir = joinpath(dir, "node_modules", "skipped")
            mkpath(skipped_dir)
            write(joinpath(skipped_dir, "model.json"), JSON3.write(Dict(
                "id" => "should-not-load",
                "sourceFile" => joinpath("..", "..", "oscillator", "model.jl"),
                "constructorName" => "demo_custom_model"
            )))
            visible_manifests = DynamicsKitWorkbench._workbench_model_manifest_paths(dir)
            @test !any(occursin("node_modules", path) for path in visible_manifests)

            msg = error_message(() -> DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}()))
            @test occursin("Provide a Julia source file path", something(msg, ""))

            empty_dir = joinpath(dir, "empty")
            mkpath(empty_dir)
            msg = error_message(() -> DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => empty_dir)))
            @test occursin("No custom model manifests were found", something(msg, ""))

            unrelated_json = joinpath(dir, "config.json")
            write(unrelated_json, JSON3.write(Dict("ok" => true)))
            msg = error_message(() -> DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => unrelated_json)))
            @test occursin("must be named 'model.json' or '*.model.json'", something(msg, ""))

            broken_dir = joinpath(dir, "broken-manifest")
            mkpath(broken_dir)
            missing_source_manifest = joinpath(broken_dir, "model.json")
            write(missing_source_manifest, JSON3.write(Dict(
                "id" => "broken-missing-source",
                "constructorName" => "demo_custom_model"
            )))
            msg = error_message(() -> DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => missing_source_manifest)))
            @test occursin("must define 'sourceFile'", something(msg, ""))

            missing_ctor_manifest = joinpath(broken_dir, "missing-ctor.model.json")
            write(missing_ctor_manifest, JSON3.write(Dict(
                "id" => "broken-missing-ctor",
                "sourceFile" => joinpath("..", "oscillator", "model.jl")
            )))
            msg = error_message(() -> DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => missing_ctor_manifest)))
            @test occursin("must define 'constructorName'", something(msg, ""))

            missing_file_manifest = joinpath(broken_dir, "missing-file.model.json")
            write(missing_file_manifest, JSON3.write(Dict(
                "id" => "broken-missing-file",
                "sourceFile" => "nope.jl",
                "constructorName" => "demo_custom_model"
            )))
            msg = error_message(() -> DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => missing_file_manifest)))
            @test occursin("Custom model source file not found", something(msg, ""))

            duplicate_dir = joinpath(dir, "duplicate-ids")
            mkpath(joinpath(duplicate_dir, "one"))
            mkpath(joinpath(duplicate_dir, "two"))
            write(joinpath(duplicate_dir, "one", "model.json"), JSON3.write(Dict(
                "id" => "duplicate-demo",
                "sourceFile" => joinpath("..", "..", "oscillator", "model.jl"),
                "constructorName" => "demo_custom_model"
            )))
            write(joinpath(duplicate_dir, "two", "model.json"), JSON3.write(Dict(
                "id" => "duplicate-demo",
                "sourceFile" => joinpath("..", "..", "oscillator", "model.jl"),
                "constructorName" => "demo_custom_model"
            )))
            msg = error_message(() -> DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => duplicate_dir)))
            @test occursin("Duplicate imported id", something(msg, ""))

            partial_dir = joinpath(dir, "partial-invalid")
            mkpath(joinpath(partial_dir, "valid"))
            mkpath(joinpath(partial_dir, "invalid"))
            write(joinpath(partial_dir, "valid", "model.json"), JSON3.write(Dict(
                "id" => "partial-valid",
                "label" => "Partial valid",
                "sourceFile" => joinpath("..", "..", "oscillator", "model.jl"),
                "constructorName" => "demo_custom_model"
            )))
            invalid_model_path = joinpath(partial_dir, "invalid", "model.jl")
            write(invalid_model_path, "broken_constructor() = 123\n")
            write(joinpath(partial_dir, "invalid", "model.json"), JSON3.write(Dict(
                "id" => "partial-invalid",
                "sourceFile" => "model.jl",
                "constructorName" => "broken_constructor"
            )))
            partial_result = DynamicsKitWorkbench._register_imported_systems(Dict{String, Any}("filePath" => partial_dir))
            @test partial_result["importedCount"] == 1
            @test partial_result["skippedCount"] == 1
            @test length(partial_result["systems"]) == 1
            @test only(partial_result["systems"])["id"] == "imported:partial-valid"
            @test length(partial_result["errors"]) == 1
            @test occursin("did not return a DynamicalSystem", partial_result["errors"][1]["message"])
            lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
                @test haskey(DynamicsKitWorkbench._WORKBENCH_IMPORTED_SPECS, "imported:partial-valid")
                @test !haskey(DynamicsKitWorkbench._WORKBENCH_IMPORTED_SPECS, "imported:partial-invalid")
            end
            push!(imported_ids, "imported:partial-valid")
        end

        lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            for spec_id in unique(imported_ids)
                pop!(DynamicsKitWorkbench._WORKBENCH_IMPORTED_SPECS, spec_id, nothing)
            end
        end
    end

    @testset "Uploaded imports (content instead of paths)" begin
        imported_ids = String[]
        mktempdir() do dir
            error_message(f) = try
                f()
                nothing
            catch err
                sprint(showerror, err)
            end

            source_text = """
function uploaded_demo_model(; damping::Float64=0.2)
    f! = function(du, u, p, t)
        x, y = u
        a = p[1]
        b = length(p) >= 2 ? p[2] : 0.4
        d = length(p) >= 3 ? p[3] : damping
        du[1] = y
        du[2] = -a * x - b * y + d * (1 - x^2) * y
        nothing
    end
    section = PoincareSection(
        (u, t, integrator) -> u[2];
        direction=:up,
        projection=[1],
        template=[0.0, 0.0]
    )
    ContinuousODE(
        f!, 2, section, [:a, :b, :d], "Uploaded demo oscillator";
        tspan_hint=20.0,
        default_initial_state=[0.1, 0.0],
        default_params=[1.2, 0.4, damping]
    )
end
"""

            withenv("BIFURCATIONEXPLORER_WORKBENCH_UPLOAD_DIR" => joinpath(dir, "uploads")) do
                # Direct .jl upload with the constructor contract.
                uploaded = DynamicsKitWorkbench._register_uploaded_system(Dict{String, Any}(
                    "files" => [Dict("name" => "uploaded_demo.jl", "content" => source_text)],
                    "constructorName" => "uploaded_demo_model",
                    "label" => "Uploaded demo"
                ))
                @test uploaded["importedCount"] == 1
                spec = only(uploaded["systems"])
                push!(imported_ids, spec["id"])
                @test spec["label"] == "Uploaded demo"
                # The written file is confined to the uploads dir.
                source_path = lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
                    DynamicsKitWorkbench._WORKBENCH_IMPORTED_SPECS[spec["id"]]["importSource"]["filePath"]
                end
                @test startswith(normpath(abspath(source_path)), normpath(abspath(joinpath(dir, "uploads"))))

                # A dropped model.jl + model.json pair resolves like a manifest on disk.
                pair = DynamicsKitWorkbench._register_uploaded_system(Dict{String, Any}(
                    "files" => [
                        Dict("name" => "model.jl", "content" => source_text),
                        Dict("name" => "model.json", "content" => String(JSON3.write(Dict(
                            "id" => "uploaded-manifest-demo",
                            "label" => "Uploaded manifest demo",
                            "sourceFile" => "model.jl",
                            "constructorName" => "uploaded_demo_model"
                        ))))
                    ]
                ))
                @test pair["importedCount"] == 1
                pair_spec = only(pair["systems"])
                push!(imported_ids, pair_spec["id"])
                @test pair_spec["id"] == "imported:uploaded-manifest-demo"

                # Sandboxing and contract errors.
                msg = error_message(() -> DynamicsKitWorkbench._register_uploaded_system(Dict{String, Any}(
                    "files" => [Dict("name" => "../escape.jl", "content" => source_text)],
                    "constructorName" => "uploaded_demo_model"
                )))
                @test occursin("plain file names", something(msg, ""))

                msg = error_message(() -> DynamicsKitWorkbench._register_uploaded_system(Dict{String, Any}(
                    "files" => [Dict("name" => "notes.txt", "content" => "hello")]
                )))
                @test occursin("Julia source files", something(msg, ""))

                msg = error_message(() -> DynamicsKitWorkbench._register_uploaded_system(Dict{String, Any}(
                    "files" => [Dict("name" => "a.jl", "content" => "f() = 1"), Dict("name" => "b.jl", "content" => "g() = 2")]
                )))
                @test occursin("one Julia source file", something(msg, ""))

                msg = error_message(() -> DynamicsKitWorkbench._register_uploaded_system(Dict{String, Any}(
                    "files" => [Dict("name" => "big.jl", "content" => repeat("x", 1_000_001))],
                    "constructorName" => "f"
                )))
                @test occursin("limited to", something(msg, ""))

                msg = error_message(() -> DynamicsKitWorkbench._register_uploaded_system(Dict{String, Any}()))
                @test occursin("at least one file", something(msg, ""))
            end
        end

        lock(DynamicsKitWorkbench._WORKBENCH_LOCK) do
            for spec_id in unique(imported_ids)
                pop!(DynamicsKitWorkbench._WORKBENCH_IMPORTED_SPECS, spec_id, nothing)
            end
        end
    end

    @testset "Selection normalization and period batching" begin
        selection = DynamicsKitWorkbench._normalize_selection(Dict(
            "xMin" => 0.42,
            "xMax" => 0.11,
            "yMin" => 7.5,
            "yMax" => -2.0
        ))
        @test selection.xMin ≈ 0.11
        @test selection.xMax ≈ 0.42
        @test selection.yMin ≈ -2.0
        @test selection.yMax ≈ 7.5

        batches = DynamicsKitWorkbench._batch_periods(
            [1, 2, 3, 4, 5],
            [0.10, 0.22, 0.38, 0.48],
            Dict(
                "highPeriodSplitAt" => 2,
                "highPeriodSkeletons" => [0.48],
                "maxBranchesPerPeriod" => 4,
                "highPeriodMaxBranchesPerPeriod" => 2
            )
        )
        @test length(batches) == 2
        @test batches[1].periods == [1, 2]
        @test batches[2].periods == [3, 4, 5]
        @test batches[2].skeletons == [0.48]
    end

    @testset "Skeleton-parameter suggestions" begin
        params = [0.1, 0.2, 0.3, 0.4, 0.5, 0.6]
        detected = [0, 1, 1, 2, 2, 4]
        values, matches, source = DynamicsKitWorkbench._select_suggested_skeleton_params(params, detected, [1, 2, 4])
        @test source == "period-scan"
        @test values == [0.25, 0.45, 0.6]
        @test length(matches) == 3

        fallback_values, fallback_matches, fallback_source = DynamicsKitWorkbench._select_suggested_skeleton_params(params, fill(0, length(params)), [3])
        @test fallback_source == "fallback"
        @test isempty(fallback_matches)
        @test length(fallback_values) >= 1
        @test all(first(params) <= value <= last(params) for value in fallback_values)
    end

    @testset "Manual refinement config scales continuation settings" begin
        base = ContinuationConfig(
            p_min=0.05,
            p_max=0.60,
            ds=0.004,
            dsmax=0.02,
            dsmin=1e-7,
            max_steps=800,
            newton_tol=1e-8,
            newton_max_iter=30,
            detect_bifurcation=1,
            param_index=1
        )
        cfg = DynamicsKitWorkbench._manual_refinement_config(base, (xMin=0.2, xMax=0.3, yMin=-1.0, yMax=1.0); factor=4.0)
        @test cfg.from_param ≈ 0.2
        @test cfg.to_param ≈ 0.3
        @test cfg.ds ≈ 0.001
        @test cfg.dsmax <= base.dsmax
        @test cfg.max_steps >= base.max_steps
    end

    @testset "Refinement factor heuristic grows on sparse intervals" begin
        coarse_points = Any[
            (param=0.10, x1=-1.0, stable=true),
            (param=0.12, x1=-1.1, stable=true),
            (param=0.22, x1=-1.6, stable=true),
            (param=0.24, x1=-1.7, stable=true)
        ]
        coarse_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(coarse_points, Any[]),
            1,
            "Mock",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        base = ContinuationConfig(
            p_min=0.05,
            p_max=0.30,
            ds=0.01,
            dsmax=0.04,
            max_steps=200,
            newton_tol=1e-8,
            detect_bifurcation=1
        )
        factor = DynamicsKitWorkbench._suggest_refine_factor(coarse_branch, (xMin=0.11, xMax=0.23, yMin=-2.0, yMax=2.0), base)
        @test factor >= 4.0
    end

    @testset "Gap-aware trace payloads split large parameter jumps" begin
        sys = henon_map(b=0.3)
        branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(Any[
                (param=0.10, x1=0.20, x2=0.05, stable=true),
                (param=0.11, x1=0.24, x2=0.07, stable=true),
                (param=0.30, x1=0.90, x2=0.25, stable=true)
            ], Any[]),
            1,
            "Henon",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        cont_config = ContinuationConfig(
            p_min=0.0,
            p_max=0.35,
            ds=0.01,
            dsmax=0.03,
            dsmin=1e-6,
            max_steps=60,
            newton_tol=1e-8,
            newton_max_iter=20,
            detect_bifurcation=1,
            param_index=1
        )
        metadata = DynamicsKitWorkbench._branch_metadata_with_defaults(branch; source="initial", config=cont_config)
        entry = DynamicsKitWorkbench._branch_entry(branch; source="initial", metadata=metadata)
        snapshot = DynamicsKitWorkbench.WorkbenchSnapshot("snapshot-gap", "Gap snapshot", [entry], DynamicsKitWorkbench.Dates.now(), Dict{String, Any}[])
        session = DynamicsKitWorkbench.WorkbenchSession(
            "session-gap",
            "continuation",
            "henon",
            "Hénon map",
            sys,
            Dict{String, Any}("b" => 0.3),
            Dict{String, Any}(),
            [0.3],
            Dict{String, Any}("bifurcationParam" => "a"),
            Dict{String, Any}("cont_config" => cont_config),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            snapshot,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )

        trace_payload, trace_columns = DynamicsKitWorkbench._snapshot_trace_payload(session, snapshot)
        @test length(trace_payload) == 2
        @test length(trace_columns) == 1
        @test sort([length(trace["columnIndices"]) for trace in trace_payload]) == [1, 2]
    end

    @testset "Branch metadata stores numerical diagnostics" begin
        sys = DiscreteMap((x, p) -> SVector(p[1] * x[1]), 1, [:a], "Linear map")
        branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(
                Any[(param=0.5, x1=0.0, stable=true), (param=1.2, x1=0.0, stable=false)],
                Any[]
            ),
            1,
            sys.name,
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        cont_config = ContinuationConfig(p_min=0.0, p_max=1.5, ds=0.1, dsmax=0.1, param_index=1)

        metadata = DynamicsKitWorkbench._branch_metadata_with_defaults(
            branch;
            source="initial",
            config=cont_config,
            system=sys,
            base_params=[0.0]
        )
        numerics = metadata["diagnostics"]["numerics"]
        entry = DynamicsKitWorkbench._branch_entry(branch; source="initial", metadata=metadata)
        summary = DynamicsKitWorkbench._branch_summary(entry)

        @test numerics["residualNorms"] ≈ [0.0, 0.0]
        @test numerics["maxMultiplierModuli"] ≈ [0.5, 1.2]
        @test numerics["stabilityFlags"] == [true, false]
        @test summary["maxResidualNorm"] ≈ 0.0
        @test summary["maxMultiplierModulus"] ≈ 1.2
        @test DynamicsKitWorkbench._metadata_branch_stability_flags(metadata, 2) == [true, false]
    end

    @testset "Branch payloads prefer stored stability flags" begin
        evaluations = Ref(0)
        sys = DiscreteMap(
            (x, _p) -> begin
                evaluations[] += 1
                error("stored stability should avoid map evaluation")
            end,
            1,
            [:a],
            "Stored-stability map"
        )
        branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(
                Any[(param=0.1, x1=0.2, stable=false), (param=0.2, x1=0.3, stable=true)],
                Any[]
            ),
            1,
            sys.name,
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        session = DynamicsKitWorkbench.WorkbenchSession(
            "stored-stability-test",
            "continuation",
            "stored-stability",
            sys.name,
            sys,
            Dict{String, Any}(),
            Dict{String, Any}(),
            [0.0],
            Dict{String, Any}(),
            Dict{String, Any}(),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )

        traces = DynamicsKitWorkbench._session_branch_phase_payloads(session, branch)
        @test traces[1].stable == [false, true]
        @test evaluations[] == 0

        plot_traces = DynamicsKitWorkbench._session_branch_traces(session, branch)
        @test plot_traces[1].stable == [false, true]
        @test evaluations[] == 0

        recomputed_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(
                Any[(param=0.5, x1=0.0), (param=1.2, x1=0.0)],
                Any[]
            ),
            1,
            "Linear map",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        recomputed_session = deepcopy(session)
        recomputed_session.system = DiscreteMap((x, p) -> SVector(p[1] * x[1]), 1, [:a], "Linear map")
        recomputed_session.system_label = recomputed_session.system.name
        recomputed_traces = DynamicsKitWorkbench._session_branch_traces(recomputed_session, recomputed_branch)
        @test recomputed_traces[1].stable == [true, false]
    end

    @testset "Special anchor lookup tolerates branch payloads without special points" begin
        branch = BranchResult(
            (branch=Any[
                (param=0.1, x1=1.0, stable=true),
                (param=0.2, x1=1.2, stable=true),
                (param=0.3, x1=1.4, stable=true)
            ],),
            1,
            "Mock",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        entry = DynamicsKitWorkbench._branch_entry(branch; source="initial", metadata=Dict{String, Any}())
        anchors = DynamicsKitWorkbench._trace_special_anchor_indices(entry, 1:3, [0.1, 0.2, 0.3])
        @test anchors == Int[]
    end

    @testset "Special-point nearest lookup handles non-monotone params" begin
        sorted_params, sorted_order = DynamicsKitWorkbench._sorted_param_lookup([0.0, 1.0, 0.5, 0.25])
        @test sorted_params == [0.0, 0.25, 0.5, 1.0]
        @test DynamicsKitWorkbench._nearest_sorted_param_index(sorted_params, sorted_order, -1.0) == 1
        @test DynamicsKitWorkbench._nearest_sorted_param_index(sorted_params, sorted_order, 0.49) == 3
        @test DynamicsKitWorkbench._nearest_sorted_param_index(sorted_params, sorted_order, 0.9) == 2
        @test DynamicsKitWorkbench._nearest_sorted_param_index(sorted_params, sorted_order, 0.75) == 2
    end


    @testset "Workbench log locks are scoped per file" begin
        with_temp_workbench_dirs() do _paths
            log_a = DynamicsKitWorkbench._workbench_log_file_lock(joinpath(_paths.root, "a.log"))
            log_a_again = DynamicsKitWorkbench._workbench_log_file_lock(joinpath(_paths.root, ".", "a.log"))
            log_b = DynamicsKitWorkbench._workbench_log_file_lock(joinpath(_paths.root, "b.log"))
            @test log_a === log_a_again
            @test log_a !== log_b
        end
    end

    @testset "Compact branch serialization and decimated overlay traces" begin
        points = Any[
            (param=0.0, x1=0.0, x2=1.0, stable=true),
            (param=0.1, x1=0.2, x2=0.8, stable=true),
            (param=0.2, x1=0.7, x2=0.1, stable=false),
            (param=0.3, x1=0.1, x2=-0.6, stable=false)
        ]
        specials = Any[(param=0.2, x1=0.7, x2=0.1, stable=false)]
        branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(points, specials),
            1,
            "Mock",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )

        serialized = DynamicsKitWorkbench._serialize_branch_result(branch)
        @test serialized["points"]["format"] == "columnar-v1"
        @test serialized["specialPoints"]["format"] == "columnar-v1"
        @test serialized["points"]["fields"] == ["param", "x1", "x2", "stable"]
        @test serialized["points"]["columns"][1] == [0.0, 0.1, 0.2, 0.3]
        @test serialized["points"]["columns"][4] == [true, true, false, false]

        restored = DynamicsKitWorkbench._deserialize_branch_result(serialized)
        @test [pt.param for pt in restored.branch.branch] == [pt.param for pt in points]
        @test [getproperty(pt, :x1) for pt in restored.branch.branch] == [getproperty(pt, :x1) for pt in points]
        @test [getproperty(pt, :stable) for pt in restored.branch.branch] == [getproperty(pt, :stable) for pt in points]

        numerics = Dict{String, Any}(
            "status" => "ok",
            "evaluatedIndices" => [1, 2, 3, 4],
            "maxMultiplierModuli" => [0.5, 0.8, 1.2, 1.5],
            "stabilityFlags" => [true, true, false, false],
            "multiplierSpectra" => [
                [Dict{String, Any}("re" => 0.5, "im" => 0.0, "abs" => 0.5)],
                [Dict{String, Any}("re" => 0.8, "im" => 0.0, "abs" => 0.8)],
                [Dict{String, Any}("re" => -1.2, "im" => 0.0, "abs" => 1.2)],
                [Dict{String, Any}("re" => 1.5, "im" => 0.0, "abs" => 1.5)]
            ]
        )
        entry = DynamicsKitWorkbench._branch_entry(
            branch;
            source="initial",
            metadata=Dict{String, Any}("diagnostics" => Dict{String, Any}("numerics" => numerics))
        )
        restored_entry = DynamicsKitWorkbench._deserialize_branch_entry(
            DynamicsKitWorkbench._serialize_branch_entry(entry)
        )
        restored_numerics = restored_entry.metadata["diagnostics"]["numerics"]
        @test restored_numerics["maxMultiplierModuli"] == numerics["maxMultiplierModuli"]
        @test restored_numerics["stabilityFlags"] == numerics["stabilityFlags"]
        @test restored_numerics["multiplierSpectra"][3][1]["abs"] == 1.2

        legacy_serialized = Dict(
            "period" => 1,
            "systemName" => "Mock",
            "paramName" => "a",
            "timestamp" => DynamicsKitWorkbench._serialize_timestamp(DynamicsKitWorkbench.Dates.now()),
            "points" => [DynamicsKit._serialize_branch_point(point) for point in points],
            "specialPoints" => [DynamicsKit._serialize_branch_point(point) for point in specials]
        )
        restored_legacy = DynamicsKitWorkbench._deserialize_branch_result(legacy_serialized)
        @test [pt.param for pt in restored_legacy.branch.branch] == [pt.param for pt in points]

        dense_points = Any[(param=(idx - 1) / 20, x1=sin((idx - 1) / 3), x2=cos((idx - 1) / 4), stable=true) for idx in 1:21]
        dense_specials = Any[dense_points[11]]
        dense_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(dense_points, dense_specials),
            1,
            "Mock",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        dense_entry = DynamicsKitWorkbench._branch_entry(dense_branch; source="initial", metadata=Dict{String, Any}())
        dense_snapshot = DynamicsKitWorkbench.WorkbenchSnapshot(
            "mock-snapshot",
            "Mock snapshot",
            [dense_entry],
            DynamicsKitWorkbench.Dates.now(),
            Dict{String, Any}[]
        )
        test_sys = DynamicsKitWorkbench.DiscreteMap((x, _p) -> SVector(x[1], x[2]), 2, [:a], "Mock map")
        dense_session = DynamicsKitWorkbench.WorkbenchSession(
            "mock-session",
            "continuation",
            "henon",
            "Mock map",
            test_sys,
            Dict{String, Any}(),
            Dict{String, Any}(),
            [0.3],
            Dict{String, Any}("plotMaxTracePoints" => 8),
            Dict{String, Any}(),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            dense_snapshot,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )

        dense_plot = DynamicsKitWorkbench._session_payload(dense_session)["plot"]
        dense_snapshot_payload = dense_plot["currentSnapshot"]
        dense_trace = only(dense_snapshot_payload["traces"])
        dense_columns = dense_snapshot_payload["traceColumns"][dense_trace["columnRef"]]
        dense_selected_x1 = [dense_columns["x1"][idx] for idx in dense_trace["columnIndices"]]
        @test dense_trace["decimated"] == true
        @test dense_trace["originalPointCount"] == length(dense_points)
        @test dense_trace["pointCount"] == length(dense_trace["columnIndices"])
        @test length(dense_trace["columnIndices"]) < length(dense_points)
        @test !haskey(dense_trace, "diagnostics")
        @test haskey(only(dense_snapshot_payload["branches"]), "diagnostics")
        @test dense_columns["param"][first(dense_trace["columnIndices"])] ≈ dense_points[1].param
        @test dense_columns["param"][last(dense_trace["columnIndices"])] ≈ dense_points[end].param
        dense_original_indices = [dense_columns["pointIndex"][idx] for idx in dense_trace["columnIndices"]]
        @test 11 in dense_original_indices
        @test maximum(getproperty.(dense_points, :x1)) in dense_selected_x1
        @test minimum(getproperty.(dense_points, :x1)) in dense_selected_x1

        export_plot = DynamicsKitWorkbench._plot_payload(dense_session; for_export=true)
        export_snapshot = export_plot["currentSnapshot"]
        export_trace = only(export_snapshot["traces"])
        export_columns = export_snapshot["traceColumns"][export_trace["columnRef"]]
        @test export_trace["decimated"] == false
        @test export_trace["pointCount"] == export_trace["originalPointCount"]
        @test length(export_columns["param"]) == length(dense_points)

        legacy_branch_json = JSON3.write(Dict(
            "period" => dense_branch.period,
            "systemName" => dense_branch.system_name,
            "paramName" => String(dense_branch.param_name),
            "timestamp" => DynamicsKitWorkbench._serialize_timestamp(dense_branch.timestamp),
            "points" => [DynamicsKit._serialize_branch_point(point) for point in DynamicsKitWorkbench._branch_points(dense_branch)],
            "specialPoints" => [DynamicsKit._serialize_branch_point(point) for point in dense_branch.branch.specialpoint]
        ))
        compact_branch_json = JSON3.write(DynamicsKitWorkbench._serialize_branch_result(dense_branch))
        @test ncodeunits(compact_branch_json) < ncodeunits(legacy_branch_json)

        swap_map = DiscreteMap(
            (x, p) -> SVector(x[2], x[1]),
            2,
            [:a],
            "Phase swap"
        )
        swap_points = Any[
            (param=0.1, x1=0.0, x2=1.0, stable=true),
            (param=0.2, x1=1.1, x2=0.1, stable=true),
            (param=0.3, x1=0.2, x2=1.2, stable=true)
        ]
        swap_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(swap_points, Any[]),
            2,
            "Phase swap",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        swap_session = DynamicsKitWorkbench.WorkbenchSession(
            "swap-session",
            "atlas",
            "swap-map",
            "Phase swap",
            swap_map,
            Dict{String, Any}(),
            Dict{String, Any}(),
            [0.0],
            Dict{String, Any}(),
            Dict{String, Any}(),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )
        swap_traces = DynamicsKitWorkbench._session_branch_phase_payloads(swap_session, swap_branch)
        @test length(swap_traces) == 2
        @test swap_traces[1].states[1] ≈ [0.0, 0.1, 0.2]
        @test swap_traces[2].states[1] ≈ [1.0, 1.1, 1.2]

        function harmonic_flip_oscillator()
            function f!(du, u, p, t)
                du[1] = u[2]
                du[2] = -u[1]
                nothing
            end

            section = PoincareSection(
                (u, t, integrator) -> u[2];
                direction=:both,
                projection=[1],
                template=[0.0, 0.0]
            )

            ContinuousODE(
                f!, 2, section, [:ω], "Harmonic flip";
                tspan_hint=4.0,
                default_initial_state=[1.0, 0.0],
                default_params=[1.0]
            )
        end

        flip_sys = harmonic_flip_oscillator()
        flip_points = Any[
            (param=1.0, x1=1.0, stable=true),
            (param=1.0, x1=-1.1, stable=true),
            (param=1.0, x1=1.2, stable=true)
        ]
        flip_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(flip_points, Any[]),
            2,
            flip_sys.name,
            :ω,
            DynamicsKitWorkbench.Dates.now()
        )
        flip_session = DynamicsKitWorkbench.WorkbenchSession(
            "flip-session",
            "atlas",
            "flip-oscillator",
            flip_sys.name,
            flip_sys,
            Dict{String, Any}(),
            Dict{String, Any}(),
            [1.0],
            Dict{String, Any}("reltol" => 1e-10, "abstol" => 1e-10),
            Dict{String, Any}(),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )
        flip_traces = DynamicsKitWorkbench._session_branch_phase_payloads(flip_session, flip_branch)
        @test length(flip_traces) == 2
        @test flip_traces[1].states[1] ≈ [1.0, 1.1, 1.2] atol=5e-3
        @test flip_traces[2].states[1] ≈ [-1.0, -1.1, -1.2] atol=5e-3

        # A branch where continuation hops between two coexisting period-1 orbits in
        # the middle of the parameter range. Phase alignment cannot reconcile the
        # hop because the two phases live in different basins, so the trace payload
        # must surface the discontinuity through its `breaks` field, splitting the
        # polyline so the rendered diagram doesn't stitch the unrelated points.
        hop_map = DiscreteMap(
            (x, p) -> SVector(x[1], x[2]),
            2,
            [:a],
            "Identity"
        )
        hop_points = Any[
            (param=0.10, x1=0.00, x2=0.10, stable=true),
            (param=0.11, x1=0.01, x2=0.11, stable=true),
            (param=0.12, x1=0.02, x2=0.12, stable=true),
            (param=0.13, x1=0.03, x2=0.13, stable=true),
            (param=0.14, x1=5.00, x2=5.10, stable=true),
            (param=0.15, x1=5.01, x2=5.11, stable=true),
            (param=0.16, x1=5.02, x2=5.12, stable=true),
            (param=0.17, x1=5.03, x2=5.13, stable=true)
        ]
        hop_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(hop_points, Any[]),
            1,
            "Coexisting orbit hop",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        hop_session = DynamicsKitWorkbench.WorkbenchSession(
            "hop-session",
            "atlas",
            "hop-map",
            "Coexisting orbit hop",
            hop_map,
            Dict{String, Any}(),
            Dict{String, Any}(),
            [0.0],
            Dict{String, Any}(),
            Dict{String, Any}(),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            nothing,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )
        hop_traces = DynamicsKitWorkbench._session_branch_phase_payloads(hop_session, hop_branch)
        @test length(hop_traces) == 1
        @test 4 in hop_traces[1].breaks

        # _trace_gap_segment_runs respects break_after by splitting at the marked index.
        broken_runs = DynamicsKitWorkbench._trace_gap_segment_runs(
            collect(1:5), Float64[0.1, 0.2, 0.3, 0.4, 0.5];
            gap_threshold=Inf,
            break_after=Set([3])
        )
        @test broken_runs == [[1, 2, 3], [4, 5]]

        # Non-contiguous indices split into separate runs. This is load-bearing
        # for phase-aligned visualisation: `_session_branch_phase_payloads`
        # rotates orbit positions into `phase_states[phase]` via a per-point
        # alignment shift, and that shift can change between two stable indices
        # that aren't adjacent in the source array. Splitting on
        # non-consecutivity keeps each run phase-consistent so the frontend
        # coalesce doesn't end up joining points from different orbit phases.
        flicker_runs = DynamicsKitWorkbench._trace_gap_segment_runs(
            [1, 3, 5], Float64[0.1, 0.2, 0.3, 0.4, 0.5];
            gap_threshold=Inf
        )
        @test flicker_runs == [[1], [3], [5]]

        # And a real parameter gap still splits the run.
        gap_runs = DynamicsKitWorkbench._trace_gap_segment_runs(
            [1, 2, 3], Float64[0.1, 0.15, 5.0];
            gap_threshold=1.0
        )
        @test gap_runs == [[1, 2], [3]]

        function legacy_trace_run_payload(raw_trace, indices::AbstractVector{<:Integer}, entry::DynamicsKitWorkbench.WorkbenchBranchEntry;
                                          period::Int,
                                          regime::Int,
                                          phase::Int,
                                          stability::String)
            properties = Dict{String, Any}(
                "param" => raw_trace.params[indices],
                "pointIndex" => collect(indices),
                "period" => fill(period, length(indices)),
                "phase" => fill(phase, length(indices)),
                "regime" => fill(regime, length(indices)),
                "stabilityCode" => fill(stability == "stable" ? 1 : 0, length(indices))
            )
            for (label, values) in zip(raw_trace.labels, raw_trace.states)
                properties[label] = values[indices]
            end
            Dict(
                "branchId" => entry.id,
                "period" => period,
                "regime" => regime,
                "phase" => phase,
                "stability" => stability,
                "source" => entry.source,
                "x" => raw_trace.params[indices],
                "y" => raw_trace.states[1][indices],
                "properties" => properties,
                "availableProperties" => ["param", raw_trace.labels..., "period", "phase", "regime", "stabilityCode", "pointIndex"],
                "diagnostics" => get(entry.metadata, "diagnostics", Dict{String, Any}())
            )
        end

        function legacy_snapshot_payload(session::DynamicsKitWorkbench.WorkbenchSession, snapshot::DynamicsKitWorkbench.WorkbenchSnapshot)
            period_counters = Dict{Int, Int}()
            traces = Dict{String, Any}[]
            cont_config = get(session.data, "cont_config", nothing)
            gap_threshold = cont_config isa ContinuationConfig ? 4.0 * abs(cont_config.ds) : Inf

            for entry in snapshot.branches
                br = entry.branch
                period_counters[br.period] = get(period_counters, br.period, 0) + 1
                regime = period_counters[br.period]
                raw_traces = DynamicsKitWorkbench._session_branch_phase_payloads(session, br)
                for (phase, raw_trace) in enumerate(raw_traces)
                    primary_values = raw_trace.states[1]
                    stable_idx = [i for i in eachindex(primary_values) if raw_trace.stable[i] && isfinite(primary_values[i])]
                    unstable_idx = [i for i in eachindex(primary_values) if !raw_trace.stable[i] && isfinite(primary_values[i])]
                    for run in DynamicsKitWorkbench._trace_gap_segment_runs(stable_idx, raw_trace.params; gap_threshold=gap_threshold)
                        push!(traces, legacy_trace_run_payload(raw_trace, run, entry; period=br.period, regime=regime, phase=phase, stability="stable"))
                    end
                    for run in DynamicsKitWorkbench._trace_gap_segment_runs(unstable_idx, raw_trace.params; gap_threshold=gap_threshold)
                        push!(traces, legacy_trace_run_payload(raw_trace, run, entry; period=br.period, regime=regime, phase=phase, stability="unstable"))
                    end
                end
            end

            state_labels = DynamicsKitWorkbench._state_axis_labels(session.system isa ContinuousODE ? state_dim(session.system) : session.system.dim)
            Dict(
                "id" => snapshot.id,
                "label" => snapshot.label,
                "createdAt" => string(snapshot.created_at),
                "stateLabels" => state_labels,
                "availableProperties" => ["param", state_labels..., "period", "phase", "regime", "stabilityCode", "pointIndex"],
                "branches" => [DynamicsKitWorkbench._branch_summary(branch_entry) for branch_entry in snapshot.branches],
                "traces" => traces,
                "refinementSummary" => copy(snapshot.refinement_summary)
            )
        end

        contiguous_points = Any[(param=(idx - 1) / 1999, x1=sin(idx / 400), x2=cos(idx / 600), stable=true) for idx in 1:2000]
        contiguous_branch = BranchResult(
            DynamicsKitWorkbench.CombinedBranchResult(contiguous_points, Any[contiguous_points[800], contiguous_points[1600]]),
            4,
            "Mock",
            :a,
            DynamicsKitWorkbench.Dates.now()
        )
        contiguous_entry = DynamicsKitWorkbench._branch_entry(contiguous_branch; source="initial", metadata=Dict{String, Any}())
        contiguous_snapshot = DynamicsKitWorkbench.WorkbenchSnapshot(
            "contiguous-snapshot",
            "Contiguous snapshot",
            [contiguous_entry],
            DynamicsKitWorkbench.Dates.now(),
            Dict{String, Any}[]
        )
        contiguous_cont_config = ContinuationConfig(
            p_min=0.0,
            p_max=1.0,
            ds=0.001,
            dsmax=0.004,
            dsmin=1e-7,
            max_steps=400,
            newton_tol=1e-8,
            newton_max_iter=20,
            detect_bifurcation=1,
            param_index=1
        )
        contiguous_session = DynamicsKitWorkbench.WorkbenchSession(
            "contiguous-session",
            "continuation",
            "henon",
            "Hénon map",
            test_sys,
            Dict{String, Any}("b" => 0.3),
            Dict{String, Any}(),
            [0.3],
            Dict{String, Any}("plotMaxTracePoints" => 300),
            Dict{String, Any}("cont_config" => contiguous_cont_config),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
            contiguous_snapshot,
            nothing,
            nothing,
            0.0,
            0.0,
            nothing,
            nothing,
            nothing,
            false,
            Dict{String, Any}()
        )

        legacy_snapshot_json = JSON3.write(legacy_snapshot_payload(contiguous_session, contiguous_snapshot))
        compact_snapshot_payload = DynamicsKitWorkbench._snapshot_payload(contiguous_session, contiguous_snapshot)
        compact_snapshot_json = JSON3.write(compact_snapshot_payload)
        @test ncodeunits(compact_snapshot_json) < ncodeunits(legacy_snapshot_json)
        @test count(trace -> get(trace, "decimated", false), compact_snapshot_payload["traces"]) == 4
    end

    @testset "Workbench assets are served" begin
        # The server serves the built ui/ app verbatim: index.html + favicon
        # at the root and Vite's hashed bundles under assets/.
        response = DynamicsKitWorkbench._static_asset_response("/")
        @test response.status == 200
        content_type = only([String(v) for (k, v) in response.headers if lowercase(String(k)) == "content-type"])
        @test occursin("text/html", content_type)
        html_body = String(Vector{UInt8}(response.body))
        @test occursin("""<div id="root">""", html_body)

        script_match = match(r"src=\"(/assets/[^\"]+\.js)\"", html_body)
        @test script_match !== nothing
        js_response = DynamicsKitWorkbench._static_asset_response(String(script_match.captures[1]))
        @test js_response.status == 200
        js_content_type = only([String(v) for (k, v) in js_response.headers if lowercase(String(k)) == "content-type"])
        @test occursin("application/javascript", js_content_type)

        css_match = match(r"href=\"(/assets/[^\"]+\.css)\"", html_body)
        @test css_match !== nothing
        css_response = DynamicsKitWorkbench._static_asset_response(String(css_match.captures[1]))
        @test css_response.status == 200

        favicon_response = DynamicsKitWorkbench._static_asset_response("/favicon.ico")
        @test favicon_response.status == 200
        favicon_type = only([String(v) for (k, v) in favicon_response.headers if lowercase(String(k)) == "content-type"])
        @test occursin("image/svg", favicon_type)

        # A cached index.html would keep naming the previous build's bundles.
        cache_control = response -> only([
            String(v) for (k, v) in response.headers if lowercase(String(k)) == "cache-control"
        ])
        @test cache_control(response) == "no-cache"
        @test cache_control(favicon_response) == "no-cache"
        @test occursin("immutable", cache_control(js_response))
        @test occursin("immutable", cache_control(css_response))

        traversal_response = DynamicsKitWorkbench._static_asset_response("/assets/../index.html")
        @test traversal_response.status == 200
        @test cache_control(traversal_response) == "no-cache"

        # Path traversal stays refused.
        escape_response = DynamicsKitWorkbench._static_asset_response("/../Project.toml")
        @test escape_response.status in (403, 404)
    end

    @testset "Lazy brute-force cloud transport preserves exact export data" begin
        point_count = 2_000
        params = collect(range(0.0, 1.0; length=point_count))
        points = hcat(sin.(20 .* params), cos.(20 .* params))
        result = BruteForceResult(
            params,
            points,
            "Mock",
            :a,
            DynamicsKitWorkbench.Dates.now(),
        )
        test_sys = DynamicsKitWorkbench.DiscreteMap(
            (x, _p) -> SVector(x[1], x[2]),
            2,
            [:a],
            "Mock map",
        )
        session = DynamicsKitWorkbench.WorkbenchSession(
            "cloud-session",
            "brute_force",
            "henon",
            "Mock map",
            test_sys,
            Dict{String, Any}(),
            Dict{String, Any}(),
            [0.3],
            Dict{String, Any}(),
            Dict{String, Any}("brute_force" => result),
            DynamicsKitWorkbench.WorkbenchSnapshot[],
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

        display_plot = DynamicsKitWorkbench._plot_payload(session)
        @test isempty(only(display_plot["series"])["x"])
        @test display_plot["lazyCloud"]["lazy"] == true
        @test display_plot["lazyCloud"]["totalCount"] == point_count

        cloud = DynamicsKitWorkbench._workbench_cloud_payload(session, Dict(
            "x" => "param",
            "y" => "x1",
            "target" => "1000",
        ))
        @test cloud["sampleCount"] <= 1_000
        @test cloud["sampleCount"] < point_count
        @test cloud["windowTotal"] == point_count
        @test cloud["totalCount"] == point_count
        @test length(cloud["pointData"]["pointIndex"]) == cloud["sampleCount"]

        zoomed = DynamicsKitWorkbench._workbench_cloud_payload(session, Dict(
            "x" => "param",
            "y" => "x1",
            "target" => "1000",
            "xmin" => "0.2",
            "xmax" => "0.3",
            "ymin" => "-1",
            "ymax" => "1",
        ))
        @test zoomed["windowTotal"] < point_count
        @test zoomed["sampleCount"] == zoomed["windowTotal"]
        @test all(0.2 .<= zoomed["x"] .<= 0.3)

        export_plot = DynamicsKitWorkbench._plot_payload(session; for_export=true)
        export_series = only(export_plot["series"])
        @test length(export_series["x"]) == point_count
        @test length(export_series["y"]) == point_count
        @test length(export_plot["pointData"]["param"]) == point_count
        @test length(export_plot["pointData"]["x1"]) == point_count

        mktempdir() do dir
            result_file = joinpath(dir, "cloud-result.jld2")
            session.result_file = result_file
            DynamicsKitWorkbench._write_workbench_result_atomic(session, result_file)
            DynamicsKitWorkbench._store_workbench_display_cache!(session, display_plot)
            loaded = DynamicsKitWorkbench._load_workbench_result(result_file)
            @test haskey(loaded.data, "_display_plot_payload")
            cached_plot = DynamicsKitWorkbench._plot_payload(loaded)
            @test cached_plot["lazyCloud"]["totalCount"] == point_count
            @test isempty(only(cached_plot["series"])["x"])
            exact_loaded_plot = DynamicsKitWorkbench._plot_payload(loaded; for_export=true)
            @test length(only(exact_loaded_plot["series"])["x"]) == point_count
        end
    end

    @testset "Robust-chaos certificate catalog and schema" begin
        analyses = DynamicsKitWorkbench._workbench_analysis_specs()
        ids = [item["id"] for item in analyses]
        @test "robust_chaos" in ids

        rc_spec = only(filter(item -> item["id"] == "robust_chaos", analyses))
        @test rc_spec["label"] isa AbstractString && !isempty(rc_spec["label"])
        @test get(rc_spec, "supportsRefinement", true) == false
        @test get(rc_spec, "capabilities", Dict())["plotKind"] == "certificate"
        # Derived-only entry point: should not appear in the primary picker.
        @test get(rc_spec, "entryPoint", "") == "derived"

        schema = DynamicsKitWorkbench._workbench_analysis_option_schema()
        schema_keys = Set(String(item["key"]) for item in schema)
        @test "rcBasinsBifParam" in schema_keys
        @test "rcMinLyapunovPositiveFraction" in schema_keys
        @test "rcMinLyapunovResolvedFraction" in schema_keys
        @test "rcMinChaoticBasinFraction" in schema_keys
        @test "rcMinBasinResolvedFraction" in schema_keys

        rc_schema = filter(item -> "robust_chaos" in get(item, "appliesTo", String[]), schema)
        @test length(rc_schema) >= 5

        specs = DynamicsKitWorkbench._workbench_system_specs()
        henon_spec = only(filter(spec -> spec["id"] == "henon", specs))
        @test "robust_chaos" in henon_spec["supportedAnalyses"]

        # The standalone preset has been removed; contextual staging replaces it.
        henon_preset_ids = Set(item["id"] for item in get(henon_spec, "analysisPresets", Any[]))
        @test "henon-robust-chaos-quick" ∉ henon_preset_ids
        @test all(
            item -> item["analysisType"] != "robust_chaos",
            filter(item -> item isa AbstractDict && haskey(item, "analysisType"), get(henon_spec, "analysisPresets", Any[]))
        )

        # All systems that declare basins support should also support robust_chaos.
        for spec in specs
            supported = get(spec, "supportedAnalyses", String[])
            if "basins" in supported
                @test "robust_chaos" in supported
            end
        end
    end
end
