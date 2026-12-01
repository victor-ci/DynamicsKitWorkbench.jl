# Colpitts circuit equations: Behzad & Hamdipour, Pramana J. Phys. 95:2 (2021),
# doi:10.1007/s12043-020-02040-6, after Kennedy, IEEE TCAS-I 41:771 (1994).
# Preset ids ending in "-article" are kept so saved sessions still resolve.
function _colpitts_parameter_docs(; dynamic_beta::Bool=false)
    docs = Dict(
        "C1" => "Capacitor C1 in the Colpitts tank. Sweep it together with C2 (C1=C2) or independently in 2D maps.",
        "C2" => "Capacitor C2 in the Colpitts tank. The presets include equal-value C1=C2 sweeps and independent C1/C2 maps.",
        "V1" => "First supply/bias voltage. Several presets sweep V1 and V2 together.",
        "V2" => "Second supply/bias voltage. Several presets sweep V1 and V2 together."
    )
    if !dynamic_beta
        docs["beta"] = "Transistor current gain β. The simple and exponential variants include direct β bifurcation-diagram presets."
    end
    return docs
end

function _colpitts_constructor_options(; simple::Bool=false, dynamic_beta::Bool=false)
    options = Dict{String, Any}[
        Dict("name" => "R1", "label" => "R1", "type" => "float", "default" => simple ? 425.0 : 425.0, "min" => 10.0, "max" => 2_000.0, "step" => 1.0, "description" => "Bias resistor in the Colpitts transistor network."),
        Dict("name" => "RL", "label" => "RL", "type" => "float", "default" => simple ? 33.0 : 33.0, "min" => 1.0, "max" => 500.0, "step" => 1.0, "description" => "Series loss / load resistance in the inductor branch."),
        Dict("name" => "L1", "label" => "L1", "type" => "float", "default" => 80e-6, "min" => 1e-6, "max" => 5e-3, "step" => 1e-6, "description" => "Tank inductance used by the Colpitts oscillator model."),
        Dict("name" => "V3", "label" => "V3", "type" => "float", "default" => 0.0, "min" => -5.0, "max" => 10.0, "step" => 0.05, "description" => "Base bias offset. The equations depend on it only through V_BE = V3 − V_C2, so it shifts the V_C2 coordinate and the effective initial condition. The phase-portrait preset uses V3 = 2.5 V."),
        Dict("name" => "tspan_hint", "label" => "tspan hint", "type" => "float", "default" => 0.02, "min" => 1e-4, "max" => 0.2, "step" => 1e-4, "description" => "Suggested return-time scale for Poincaré searches and default phase-portrait integration windows.")
    ]

    if simple
        append!(options, Dict{String, Any}[
            Dict("name" => "RON", "label" => "RON", "type" => "float", "default" => 400.0, "min" => 1.0, "max" => 10_000.0, "step" => 1.0, "description" => "On-state resistance for the piecewise-linear BJT base current model."),
            Dict("name" => "VTH", "label" => "VTH", "type" => "float", "default" => 0.75, "min" => 0.0, "max" => 2.0, "step" => 0.01, "description" => "Piecewise-linear BJT conduction threshold voltage.")
        ])
    else
        append!(options, Dict{String, Any}[
            Dict("name" => "IS", "label" => "IS", "type" => "float", "default" => 1e-15, "min" => 1e-18, "max" => 1e-9, "step" => 1e-15, "description" => "BJT saturation current for the exponential collector-current model."),
            Dict("name" => "VT", "label" => "VT", "type" => "float", "default" => 26e-3, "min" => 1e-3, "max" => 0.1, "step" => 1e-3, "description" => "Thermal voltage used in the exponential BJT collector-current law.")
        ])
    end

    if dynamic_beta
        append!(options, Dict{String, Any}[
            Dict("name" => "beta_a", "label" => "β_a", "type" => "float", "default" => 328.82, "min" => 1.0, "max" => 1_000.0, "step" => 0.1, "description" => "Fitted numerator coefficient in the dynamic-β gain law."),
            Dict("name" => "beta_b", "label" => "β_b", "type" => "float", "default" => 0.00025, "min" => 1e-6, "max" => 0.1, "step" => 1e-5, "description" => "Current scale in the fitted dynamic-β law."),
            Dict("name" => "beta_c", "label" => "β_c", "type" => "float", "default" => 0.0034, "min" => 1e-5, "max" => 0.1, "step" => 1e-4, "description" => "High-current roll-off scale in the fitted dynamic-β law."),
            Dict("name" => "beta_floor", "label" => "β floor", "type" => "float", "default" => 1e-3, "min" => 0.0, "max" => 1.0, "step" => 1e-3, "description" => "Minimum dynamic β enforced to avoid division by zero in the exponential model.")
        ])
    end

    return options
end

function _colpitts_simple_phase_document_preset()
    return Dict(
        "id" => "colpitts_simple-phase-document",
        "label" => "Phase portrait: C1=C2=53 nF, β=200",
        "description" => "Phase portrait at C1=C2=53 nF, β=200, V1=3 V, V2=0 V, V3=2.5 V, R1=400 Ω, RL=40 Ω, L1=100 µH, RON=100 Ω, with the final 5% of the trajectory and the last 10 Poincaré crossings retained.",
        "analysisType" => "phase_portrait",
        "systemOptions" => Dict(
            "R1" => 400.0,
            "RL" => 40.0,
            "L1" => 100e-6,
            "RON" => 100.0,
            "VTH" => 0.75,
            "V3" => 2.5,
            "tspan_hint" => 0.01
        ),
        "runConfig" => Dict(
            "analysisParams" => Dict("C1" => 53e-9, "C2" => 53e-9, "beta" => 200.0, "V1" => 3.0, "V2" => 0.0),
            "solver" => "tsit5",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 0.01,
            "phaseTailFraction" => 0.05,
            "phasePoincareCrossings" => 10,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-7,
            "abstol" => 1e-7
        )
    )
end

function _colpitts_simple_beta_continuation_run_config()
    return Dict(
        "analysisParams" => Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 120.0, "V1" => 5.0, "V2" => 5.0),
        "bifurcationParam" => "beta",
        "paramMin" => 100.0,
        "paramMax" => 135.0,
        "periods" => [1],
        "skeletonParams" => [120.0],
        "skeletonParam" => 120.0,
        "bfSteps" => 80,
        "bfIterations" => 180,
        "bfTransient" => 120,
        "solver" => "tsit5",
        "nInitial" => 6,
        "ds" => 0.5,
        "dsmax" => 1.0,
        "dsmin" => 1e-5,
        "maxSteps" => 120,
        "newtonTol" => 1e-4,
        "newtonMaxIter" => 50,
        "tol" => 1e-5,
        "maxIter" => 80,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 1,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.1,
        "reuseNeighborSeeds" => false,
        "searchMin" => [4.6, -0.95],
        "searchMax" => [5.8, -0.4]
    )
end

function _colpitts_voltage_cascade_run_config(; dynamic_beta::Bool=false)
    analysis_params = dynamic_beta ?
        Dict("C1" => 40e-9, "C2" => 40e-9, "V1" => 1.95, "V2" => 1.95) :
        Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 265.0, "V1" => 1.95, "V2" => 1.95)

    return Dict(
        "analysisParams" => analysis_params,
        "bifurcationParam" => "V1",
        "linkedBifurcationParams" => ["V2"],
        "paramMin" => 1.25,
        "paramMax" => 1.97,
        "periods" => [1, 2, 4],
        "skeletonParams" => [1.5, 1.85],
        "highPeriodSplitAt" => 2,
        "highPeriodSkeletons" => [1.95],
        "highPeriodMaxBranchesPerPeriod" => 1,
        "skeletonParam" => 1.95,
        "bfSteps" => 80,
        "bfIterations" => 220,
        "bfTransient" => 160,
        "solver" => "tsit5",
        "nInitial" => 8,
        "ds" => 0.01,
        "dsmax" => 0.03,
        "dsmin" => 1e-5,
        "maxSteps" => 220,
        "newtonTol" => 1e-6,
        "newtonMaxIter" => 40,
        "tol" => 1e-5,
        "maxIter" => 80,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 1,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.05,
        "reuseNeighborSeeds" => false,
        "searchMin" => [2.0, -0.82],
        "searchMax" => [2.8, -0.70]
    )
end

function _atlas_run_config(base::AbstractDict{<:AbstractString, <:Any}; overrides::AbstractDict{<:AbstractString, <:Any}=Dict{String, Any}())
    return Dict{String, Any}(merge(
        Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(base)),
        Dict(
            "atlasReconSteps" => 20,
            "atlasReconPrecision" => 1e-4,
            "atlasWindowMinSupport" => 2,
            "atlasWindowMergeGap" => 1,
            "atlasSeedPointsPerWindow" => 4,
            "atlasSeedBoxPadding" => 0.15,
            "atlasSkeletonRetryBudget" => 3,
            "atlasContinuationRetryBudget" => 3,
            "atlasMaxRefinementDepth" => 1,
            "atlasCoverageThreshold" => 0.2,
            "atlasBranchSwitching" => true,
            "threaded" => false
        ),
        Dict{String, Any}(String(k) => _plain(v) for (k, v) in pairs(overrides))
    ))
end

function _henon_atlas_preset()
    run_config = _atlas_run_config(
        Dict(
            "analysisParams" => Dict("a" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.0,
            "paramMax" => 0.35,
            "periods" => [1],
            "bfSteps" => 24,
            "bfIterations" => 120,
            "bfTransient" => 80,
            "ds" => 0.01,
            "dsmax" => 0.03,
            "dsmin" => 1e-6,
            "maxSteps" => 160,
            "newtonTol" => 1e-10,
            "newtonMaxIter" => 40,
            "searchMin" => [-2.0, -1.0],
            "searchMax" => [2.0, 1.0],
            "reuseNeighborSeeds" => false
        )
    )
    return Dict(
        "id" => "henon-atlas-low-period",
        "label" => "Branch atlas: low-period window",
        "description" => "Fast Hénon atlas preset for the low-period period-1 window near a ∈ [0, 0.35], intended as a reliable first atlas run.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

# Canonical Hénon parameters: the (a, b) = (1.4, 0.3) strange attractor and the
# a-cascade at b = 0.3 (Hénon 1976).
function _henon_continuation_preset()
    return Dict(
        "id" => "henon-continuation-period1",
        "label" => "Continuation: period-1 fixed point in a",
        "description" => "Pseudo-arclength continuation of the Hénon period-1 fixed point across a ∈ [0, 0.4] at b = 0.3, from the stable regime up to the first period-doubling near a ≈ 0.3675.",
        "analysisType" => "continuation",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.0,
            "paramMax" => 0.4,
            "periods" => [1],
            "skeletonParams" => [0.2],
            "skeletonParam" => 0.2,
            "maxBranchesPerPeriod" => 1,
            "searchMin" => [-2.0, -1.0],
            "searchMax" => [2.0, 1.0]
        )
    )
end

function _henon_brute_force_preset()
    return Dict(
        "id" => "henon-bf-cascade",
        "label" => "Bifurcation diagram: a cascade",
        "description" => "Direct brute-force diagram of the Hénon period-doubling cascade in a ∈ [0, 1.4] at b = 0.3, rendering the route to the canonical strange attractor.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 1.0, "b" => 0.3),
            "bifurcationParam" => "a",
            "paramMin" => 0.0,
            "paramMax" => 1.4,
            "bfSteps" => 240,
            "bfIterations" => 300,
            "bfTransient" => 250
        )
    )
end

function _henon_skeleton_preset()
    return Dict(
        "id" => "henon-skeleton-multi",
        "label" => "Skeleton: low-period orbits at a=1.4",
        "description" => "Newton-Raphson skeleton search at the canonical (a, b) = (1.4, 0.3), covering period-1, period-2 and period-4 orbits embedded in the strange attractor over (x, y) ∈ [-2, 2] × [-1, 1].",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 1.4, "b" => 0.3),
            "bifurcationParam" => "a",
            "skeletonParam" => 1.4,
            "periods" => [1, 2, 4],
            "nInitial" => 14,
            "tol" => 1e-10,
            "maxIter" => 80,
            "fdStep" => 1e-6,
            "searchMin" => [-2.0, -1.0],
            "searchMax" => [2.0, 1.0]
        )
    )
end

function _henon_basins_preset()
    return Dict(
        "id" => "henon-basins-attractor",
        "label" => "Basins: period-2 attractor vs escape at a=0.7",
        "description" => "Basin map at (a, b) = (0.7, 0.3), inside the period-2 window, over (x, y) ∈ [-2, 2] × [-1, 1]: initial conditions converging to the stable period-2 orbit (labelled 2) versus those that diverge to infinity (labelled 0). A periodic operating point is used so the converging basin is colour-distinguishable from escape (a chaotic point like a = 1.4 would label the attractor 0, the same as escape).",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.7, "b" => 0.3),
            "bifurcationParam" => "a",
            "basinsBifParam" => 0.7,
            "basinsMaxPeriod" => 8,
            "basinsPrecision" => 1e-4,
            "gridXMin" => -2.0,
            "gridXMax" => 2.0,
            "gridXSteps" => 80,
            "gridYMin" => -1.0,
            "gridYMax" => 1.0,
            "gridYSteps" => 80
        )
    )
end

function _henon_bif_map_preset()
    return Dict(
        "id" => "henon-map-a-b",
        "label" => "Bifurcation map: (a, b) periodicity diagram",
        "description" => "Classic two-parameter Hénon periodicity map sweeping the nonlinearity a against the dissipation b. The periodic tongues and the chaotic sea reproduce the textbook (a, b) diagram for the Hénon family.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 1.0, "b" => 0.3),
            "mapAParam" => "a",
            "mapBParam" => "b",
            "mapAMin" => 0.0,
            "mapAMax" => 1.4,
            "mapASteps" => 80,
            "mapBMin" => 0.0,
            "mapBMax" => 0.35,
            "mapBSteps" => 80,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 240
        )
    )
end

function _henon_chaos_design_preset()
    return Dict(
        "id" => "henon-chaos-design-b",
        "label" => "Design b for robust chaos in a ∈ [1.0, 1.4]",
        "description" => "Quick coarse search of the dissipation parameter b ∈ [0.05, 0.45] for a Hénon map configuration with robust chaos across a ∈ [1.0, 1.4].",
        "analysisType" => "chaos_design",
        "analysisParams" => Dict("a" => 1.0, "b" => 0.3),
        "runConfig" => Dict(
            "bifurcationParam" => "a",
            "paramMin" => 1.0,
            "paramMax" => 1.4,
            "cdDesignParam" => "b",
            "cdDesignMin" => 0.05,
            "cdDesignMax" => 0.45,
            "cdSamplesPerAxis" => 3,
            "cdRefinementLevels" => 0,
            "cdSurvivorsPerLevel" => 1,
            "cdMaxEvaluations" => 3,
            "cdMinAmplitude" => 0.0,
            "cdMinSpectralFlatness" => 0.0,
            "cdMinRobustnessScore" => 0.0,
            "cdStateIndex" => 1,
            "cdDiscreteTransient" => 50,
            "cdDiscreteSamples" => 128,
            "cdDiscreteSampleInterval" => 1,
            "cdDiscreteWindow" => "hann",
            "lyapunovSteps" => 8,
            "lyapunovIterations" => 40,
            "lyapunovTransient" => 20,
            "bfSteps" => 8,
            "bfIterations" => 40,
            "bfTransient" => 20,
            "atlasMaxPeriod" => 2,
            "maxSteps" => 50,
            "gridXSteps" => 4,
            "gridYSteps" => 4,
            "basinsMaxPeriod" => 2,
        )
    )
end

function _henon_presets()
    return [
        _henon_atlas_preset(),
        _henon_continuation_preset(),
        _henon_brute_force_preset(),
        _henon_skeleton_preset(),
        _henon_basins_preset(),
        _henon_bif_map_preset(),
        _henon_chaos_design_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Buck converter (peak-current) presets — Iref drives the switching event; Ein
# is the input voltage. The period-1 orbit period-doubles as Iref increases.
_buck_base_params() = Dict("Iref" => 0.8, "Ein" => 10.0)

function _buck_atlas_preset()
    base = Dict{String, Any}(
        "analysisParams" => _buck_base_params(),
        "bifurcationParam" => "Iref",
        "paramMin" => 0.2,
        "paramMax" => 0.7,
        "periods" => [1],
        "bfSteps" => 32,
        "bfIterations" => 200,
        "bfTransient" => 150,
        "nInitial" => 6,
        "ds" => 0.005,
        "dsmax" => 0.02,
        "dsmin" => 1e-6,
        "maxSteps" => 200,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 35,
        "maxBranchesPerPeriod" => 1,
        "searchMin" => [0.0, 0.0],
        "searchMax" => [20.0, 5.0],
        "reuseNeighborSeeds" => false
    )
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 18,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.15,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "buck-atlas-period1-window",
        "label" => "Branch atlas: period-1 window",
        "description" => "Conservative atlas preset for the stable period-1 window of the peak-current buck converter (Iref ∈ [0.2, 0.7]), intended as a reliable first atlas run before the period-doubling cascade.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _buck_continuation_preset()
    Dict(
        "id" => "buck-continuation-period1",
        "label" => "Continuation: period-1 orbit in Iref",
        "description" => "Pseudo-arclength continuation of the period-1 buck orbit across Iref ∈ [0.2, 0.8] at Ein = 10, tracing the regulated orbit up to its first period-doubling.",
        "analysisType" => "continuation",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "paramMin" => 0.2,
            "paramMax" => 0.8,
            "periods" => [1],
            "skeletonParams" => [0.5],
            "skeletonParam" => 0.5,
            "ds" => 0.005,
            "dsmax" => 0.02,
            "maxBranchesPerPeriod" => 1,
            "searchMin" => [0.0, 0.0],
            "searchMax" => [20.0, 5.0]
        )
    )
end

function _buck_brute_force_preset()
    Dict(
        "id" => "buck-bf-cascade",
        "label" => "Bifurcation diagram: Iref cascade",
        "description" => "Direct brute-force diagram of the period-doubling cascade in the reference current Iref ∈ [0.2, 1.2] at Ein = 10.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "paramMin" => 0.2,
            "paramMax" => 1.2,
            "bfSteps" => 200,
            "bfIterations" => 260,
            "bfTransient" => 200
        )
    )
end

function _buck_skeleton_preset()
    Dict(
        "id" => "buck-skeleton-multi",
        "label" => "Skeleton: low-period orbits at Iref=0.8",
        "description" => "Newton-Raphson skeleton search at Iref = 0.8, Ein = 10, covering period-1, period-2 and period-3 buck orbits over the (i, v) state box [0, 20] × [0, 5].",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "skeletonParam" => 0.8,
            "periods" => [1, 2, 3],
            "nInitial" => 10,
            "tol" => 1e-9,
            "maxIter" => 60,
            "fdStep" => 1e-6,
            "searchMin" => [0.0, 0.0],
            "searchMax" => [20.0, 5.0]
        )
    )
end

function _buck_basins_preset()
    Dict(
        "id" => "buck-basins-attractors",
        "label" => "Basins: attractors at Iref=0.8",
        "description" => "Basin-of-attraction map of the buck converter at Iref = 0.8, Ein = 10 over the (i, v) initial-condition box [0, 20] × [0, 3], distinguishing the coexisting switching orbits.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "bifurcationParam" => "Iref",
            "basinsBifParam" => 0.8,
            "basinsMaxPeriod" => 6,
            "basinsPrecision" => 1e-4,
            "gridXMin" => 0.0,
            "gridXMax" => 20.0,
            "gridXSteps" => 60,
            "gridYMin" => 0.0,
            "gridYMax" => 3.0,
            "gridYSteps" => 60
        )
    )
end

function _buck_bif_map_preset()
    Dict(
        "id" => "buck-map-iref-ein",
        "label" => "Bifurcation map: (Iref, Ein)",
        "description" => "Two-parameter periodicity map sweeping the reference current Iref against the input voltage Ein, showing how the period-doubling structure shifts with supply voltage.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => _buck_base_params(),
            "mapAParam" => "Iref",
            "mapBParam" => "Ein",
            "mapAMin" => 0.2,
            "mapAMax" => 1.2,
            "mapASteps" => 70,
            "mapBMin" => 8.0,
            "mapBMax" => 16.0,
            "mapBSteps" => 60,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-4,
            "mapIterations" => 260
        )
    )
end

function _buck_presets()
    [
        _buck_atlas_preset(),
        _buck_continuation_preset(),
        _buck_brute_force_preset(),
        _buck_skeleton_preset(),
        _buck_basins_preset(),
        _buck_bif_map_preset()
    ]
end

function _colpitts_simple_atlas_preset()
    run_config = _atlas_run_config(
        _colpitts_simple_beta_continuation_run_config();
        overrides=Dict(
            "bfSteps" => 32,
            "bfIterations" => 120,
            "bfTransient" => 90,
            "atlasReconSteps" => 18,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.15,
            "atlasBranchSwitching" => false,
            "maxBranchesPerPeriod" => 1
        )
    )
    return Dict(
        "id" => "colpitts_simple-atlas-beta-window",
        "label" => "Branch atlas: β period-1 window",
        "description" => "Continuation-friendly atlas preset for the simple Colpitts β sweep over the validated low-β period-1 window.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _colpitts_exponential_atlas_preset()
    run_config = _atlas_run_config(
        _colpitts_voltage_cascade_run_config();
        overrides=Dict(
            "periods" => [1],
            "bfSteps" => 28,
            "bfIterations" => 140,
            "bfTransient" => 105,
            "nInitial" => 6,
            "ds" => 0.008,
            "dsmax" => 0.02,
            "maxSteps" => 160,
            "newtonTol" => 1e-5,
            "newtonMaxIter" => 45,
            "tol" => 1e-5,
            "maxIter" => 60,
            "atlasReconSteps" => 18,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.1,
            "atlasBranchSwitching" => false,
            "maxBranchesPerPeriod" => 1
        )
    )
    return Dict(
        "id" => "colpitts_exponential-atlas-voltage-window",
        "label" => "Branch atlas: V1=V2 period-1 window",
        "description" => "Conservative atlas preset for the exponential Colpitts voltage sweep over the validated continuation-friendly period-1 window.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _colpitts_dynamic_beta_atlas_preset()
    run_config = _atlas_run_config(
        _colpitts_voltage_cascade_run_config(; dynamic_beta=true);
        overrides=Dict(
            "periods" => [1],
            "bfSteps" => 28,
            "bfIterations" => 140,
            "bfTransient" => 105,
            "nInitial" => 6,
            "ds" => 0.008,
            "dsmax" => 0.02,
            "maxSteps" => 160,
            "newtonTol" => 1e-5,
            "newtonMaxIter" => 45,
            "tol" => 1e-5,
            "maxIter" => 60,
            "atlasReconSteps" => 18,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.1,
            "atlasBranchSwitching" => false,
            "maxBranchesPerPeriod" => 1
        )
    )
    return Dict(
        "id" => "colpitts_dynamic_beta-atlas-voltage-window",
        "label" => "Branch atlas: V1=V2 period-1 window",
        "description" => "Conservative atlas preset for the dynamic-β Colpitts voltage sweep over the validated continuation-friendly period-1 window.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _vilnius_atlas_preset()
    run_config = _atlas_run_config(
        Dict(
            "bifurcationParam" => "a",
            "analysisParams" => Dict("a" => 0.2, "b" => 30.0, "ε" => 0.2),
            "paramMin" => 0.08,
            "paramMax" => 0.28,
            "periods" => [1],
            "bfSteps" => 24,
            "bfIterations" => 140,
            "bfTransient" => 110,
            "solver" => "tsit5",
            "nInitial" => 4,
            "ds" => 0.002,
            "dsmax" => 0.006,
            "dsmin" => 1e-7,
            "maxSteps" => 180,
            "newtonTol" => 1e-6,
            "newtonMaxIter" => 35,
            "tol" => 1e-5,
            "maxIter" => 24,
            "fdStep" => 1e-6,
            "maxBranchesPerPeriod" => 1,
            "reuseNeighborSeeds" => true,
            "searchMin" => [-70.0, 15.0],
            "searchMax" => [-20.0, 30.0]
        );
        overrides=Dict(
            "atlasReconSteps" => 16,
            "atlasReconPrecision" => 1e-3,
            "atlasSeedPointsPerWindow" => 3,
            "atlasCoverageThreshold" => 0.1,
            "atlasBranchSwitching" => false
        )
    )
    return Dict(
        "id" => "vilnius-atlas-period1-window",
        "label" => "Branch atlas: period-1 window",
        "description" => "Lightweight atlas preset for the Vilnius oscillator over a continuation-friendly period-1 interval.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

# Vilnius oscillator presets (continuous; Poincaré section y = 0). Sweep a at the
# (b, ε) = (30, 0.2) of Ipatovs et al. (2023); the cascade lives in a ∈ [0.05, 0.6].
_vilnius_base_params() = Dict("a" => 0.2, "b" => 30.0, "ε" => 0.2)

function _vilnius_continuation_preset()
    Dict(
        "id" => "vilnius-continuation-period1",
        "label" => "Continuation: period-1 limit cycle in a",
        "description" => "Pseudo-arclength continuation of the Poincaré period-1 fixed point across a ∈ [0.08, 0.28] at (b, ε) = (30, 0.2), inside the validated continuation-friendly window.",
        "analysisType" => "continuation",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "bifurcationParam" => "a",
            "paramMin" => 0.08,
            "paramMax" => 0.28,
            "periods" => [1],
            "skeletonParams" => [0.2],
            "skeletonParam" => 0.2,
            "solver" => "tsit5",
            "ds" => 0.002,
            "dsmax" => 0.006,
            "dsmin" => 1e-7,
            "maxSteps" => 400,
            "newtonTol" => 1e-6,
            "newtonMaxIter" => 35,
            "maxBranchesPerPeriod" => 1,
            "searchMin" => [-70.0, 15.0],
            "searchMax" => [-20.0, 30.0]
        )
    )
end

function _vilnius_brute_force_preset()
    Dict(
        "id" => "vilnius-bf-cascade",
        "label" => "Bifurcation diagram: a cascade",
        "description" => "Poincaré-section brute-force diagram across a ∈ [0.05, 0.6] at (b, ε) = (30, 0.2), rendering the period-doubling route to chaos reported by Ipatovs et al. (2023).",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "bifurcationParam" => "a",
            "paramMin" => 0.05,
            "paramMax" => 0.6,
            "bfSteps" => 180,
            "bfIterations" => 360,
            "bfTransient" => 300,
            "solver" => "tsit5"
        )
    )
end

function _vilnius_skeleton_preset()
    Dict(
        "id" => "vilnius-skeleton-period1",
        "label" => "Skeleton: period-1 orbit at a=0.2",
        "description" => "Newton-Raphson skeleton search at a = 0.2, (b, ε) = (30, 0.2), locating the stable period-1 Poincaré fixed point over the (x, z) section box [-70, -20] × [15, 30].",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "bifurcationParam" => "a",
            "skeletonParam" => 0.2,
            "periods" => [1],
            "nInitial" => 6,
            "tol" => 1e-6,
            "maxIter" => 40,
            "fdStep" => 1e-6,
            "solver" => "tsit5",
            "searchMin" => [-70.0, 15.0],
            "searchMax" => [-20.0, 30.0]
        )
    )
end

function _vilnius_phase_portrait_preset()
    Dict(
        "id" => "vilnius-phase-chaotic",
        "label" => "Phase portrait: chaotic attractor",
        "description" => "Vilnius attractor at a = 0.55, (b, ε) = (30, 0.2), integrated over many return times (the section return scale is ≈ 20) and showing the last 50% of the trajectory with up to 30 Poincaré crossings.",
        "analysisType" => "phase_portrait",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.55, "b" => 30.0, "ε" => 0.2),
            "solver" => "tsit5",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 600.0,
            "phaseTailFraction" => 0.5,
            "phasePoincareCrossings" => 30,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-8,
            "abstol" => 1e-8
        )
    )
end

function _vilnius_bif_map_preset()
    Dict(
        "id" => "vilnius-map-a-b",
        "label" => "Bifurcation map: (a, b) at ε=0.2",
        "description" => "Two-parameter periodicity map sweeping the feedback parameter a against the bias b with ε = 0.2 fixed, mapping how the cascade structure shifts with the z-subsystem bias.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => _vilnius_base_params(),
            "mapAParam" => "a",
            "mapBParam" => "b",
            "mapAMin" => 0.05,
            "mapAMax" => 0.6,
            "mapASteps" => 60,
            "mapBMin" => 20.0,
            "mapBMax" => 40.0,
            "mapBSteps" => 50,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 200,
            "solver" => "tsit5"
        )
    )
end

function _vilnius_chaos_design_preset()
    Dict(
        "id" => "vilnius-chaos-design-epsilon",
        "label" => "Design ε for the chaotic a-band",
        "description" => "Search ε ∈ [0.05, 0.25] for the Vilnius oscillator configuration that certifies the bounded chaotic band a ∈ [0.3075, 0.3675] while meeting its signal targets.",
        "analysisType" => "chaos_design",
        "analysisParams" => Dict("a" => 0.3375, "b" => 30.0, "ε" => 0.2),
        "runConfig" => Dict(
            "bifurcationParam" => "a",
            "paramMin" => 0.3075,
            "paramMax" => 0.3675,
            "cdDesignParam" => "ε",
            "cdDesignMin" => 0.05,
            "cdDesignMax" => 0.25,
            "cdSamplesPerAxis" => 5,
            "cdRefinementLevels" => 0,
            "cdSurvivorsPerLevel" => 1,
            "cdMaxEvaluations" => 5,
            "cdMinAmplitude" => 25.0,
            "cdMaxAmplitude" => 260.0,
            "cdMinSpectralFlatness" => 1e-10,
            "cdMinRobustnessScore" => 0.2,
            "cdStateIndex" => 1,
            "cdDivergenceCutoff" => 1e6,
            "spectrumTimeStart" => 0.0,
            "spectrumTimeStop" => 100.0,
            "spectrumDt" => 0.05,
            "spectrumTailFraction" => 0.5,
            "spectrumWindow" => "hann",
            "solver" => "rosenbrock23",
            "reltol" => 1e-7,
            "abstol" => 1e-8,
            "lyapunovSteps" => 5,
            "lyapunovIterations" => 40,
            "lyapunovTransient" => 20,
            "lyapunovNeutralTolerance" => 0.03,
            "bfSteps" => 4,
            "bfIterations" => 80,
            "bfTransient" => 40,
            "atlasMaxPeriod" => 2,
            "ds" => 0.005,
            "dsmax" => 0.01,
            "maxSteps" => 30,
            "gridXMin" => -0.5,
            "gridXMax" => 0.5,
            "gridXSteps" => 3,
            "gridYMin" => 18.0,
            "gridYMax" => 27.0,
            "gridYSteps" => 3,
            "basinsXIndex" => 1,
            "basinsYIndex" => 3,
            "basinsIcTemplate" => [0.0, 0.1, 0.0],
            "basinsMaxPeriod" => 2,
            "basinsPrecision" => 1e-3,
            "rcBasinsBifParam" => 0.3375,
            "rcMinLyapunovPositiveFraction" => 0.75,
            "rcMinLyapunovResolvedFraction" => 0.5,
            "rcMinChaoticBasinFraction" => 0.65,
            "rcMinBasinResolvedFraction" => 0.4,
        )
    )
end

function _vilnius_basins_preset()
    Dict(
        "id" => "vilnius-basins-chaotic-band",
        "label" => "Basins: chaotic-band midpoint",
        "description" => "Initial-condition census on the (x, z) plane at a = 0.3375, b = 30 and ε = 0.2, the representative midpoint used by the validated chaos-source design.",
        "analysisType" => "basins",
        "analysisParams" => Dict("a" => 0.3375, "b" => 30.0, "ε" => 0.2),
        "runConfig" => Dict(
            "bifurcationParam" => "a",
            "basinsBifParam" => 0.3375,
            "gridXMin" => -0.5,
            "gridXMax" => 0.5,
            "gridXSteps" => 20,
            "gridYMin" => 18.0,
            "gridYMax" => 27.0,
            "gridYSteps" => 20,
            "basinsXIndex" => 1,
            "basinsYIndex" => 3,
            "basinsIcTemplate" => [0.0, 0.1, 0.0],
            "basinsMaxPeriod" => 4,
            "basinsPrecision" => 1e-3,
            "bfIterations" => 120,
            "solver" => "rosenbrock23",
            "reltol" => 1e-7,
            "abstol" => 1e-8,
        )
    )
end

function _vilnius_presets()
    [
        _vilnius_atlas_preset(),
        _vilnius_continuation_preset(),
        _vilnius_brute_force_preset(),
        _vilnius_skeleton_preset(),
        _vilnius_phase_portrait_preset(),
        _vilnius_bif_map_preset(),
        _vilnius_basins_preset(),
        _vilnius_chaos_design_preset()
    ]
end

function _colpitts_presets(model_id::AbstractString; dynamic_beta::Bool=false)
    shared_params = dynamic_beta ? Dict("C1" => 40e-9, "C2" => 40e-9, "V1" => 5.0, "V2" => 5.0) : Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 265.0, "V1" => 5.0, "V2" => 5.0)
    continuation_run_config = if dynamic_beta || model_id == "colpitts_exponential"
        _colpitts_voltage_cascade_run_config(; dynamic_beta=dynamic_beta)
    elseif model_id == "colpitts_simple"
        _colpitts_simple_beta_continuation_run_config()
    else
        Dict(
            "analysisParams" => shared_params,
            "bifurcationParam" => "beta",
            "paramMin" => 100.0,
            "paramMax" => 300.0,
            "periods" => [1, 2],
            "skeletonParams" => [160.0, 220.0, 280.0],
            "skeletonParam" => 220.0,
            "solver" => "tsit5"
        )
    end
    shared_c_map = Dict(
        "analysisParams" => shared_params,
        "mapAParam" => "C1",
        "mapBParam" => "C2",
        "mapAMin" => 30e-9,
        "mapAMax" => 60e-9,
        "mapASteps" => 100,
        "mapBMin" => 30e-9,
        "mapBMax" => 60e-9,
        "mapBSteps" => 100,
        "mapMaxPeriod" => 10,
        "mapPrecision" => 1e-3,
        "mapIterations" => 180,
        "solver" => "tsit5"
    )

    presets = Dict{String, Any}[
        Dict(
            "id" => "$(model_id)-continuation-article",
            "label" => dynamic_beta ? "Continuation: V1=V2 sweep (P1→P4 cascade)" : model_id == "colpitts_simple" ? "Continuation: β sweep (continuable P1 window)" : model_id == "colpitts_exponential" ? "Continuation: V1=V2 sweep (P1→P4 cascade)" : "Continuation: β sweep",
            "description" => dynamic_beta ? "Continuation of the dynamic-β model along the linked V1=V2 sweep, with settings validated to recover the period-1, period-2 and period-4 branches." : model_id == "colpitts_simple" ? "Continuation of the low-β period-1 window of the β sweep, with tolerances tuned to converge reliably." : model_id == "colpitts_exponential" ? "Continuation of the exponential model along the linked V1=V2 sweep, with settings validated through period 4." : "Branch continuation for the direct β bifurcation diagram.",
            "analysisType" => "continuation",
            "runConfig" => continuation_run_config
        ),
        Dict(
            "id" => "$(model_id)-map-c1-c2-article",
            "label" => "Bifurcation map: (C1, C2) over 30–60 nF",
            "description" => "Fixed-bias C1/C2 bifurcation map (V1=V2=5 V; C1 and C2 varied independently from 30 to 60 nF).",
            "analysisType" => "bifurcation_map",
            "runConfig" => shared_c_map
        )
    ]

    if !dynamic_beta
        push!(presets, Dict(
            "id" => "$(model_id)-map-beta-cequal-article",
            "label" => "Bifurcation map: (β, C1=C2)",
            "description" => "Equal-capacitance β map (V1=V2=5 V; β varies against a linked C1=C2 sweep).",
            "analysisType" => "bifurcation_map",
            "runConfig" => Dict(
                "analysisParams" => shared_params,
                "mapAParam" => "C1",
                "mapBParam" => "beta",
                "mapALinkedParams" => ["C2"],
                "mapAMin" => 20e-9,
                "mapAMax" => 70e-9,
                "mapASteps" => 100,
                "mapBMin" => 100.0,
                "mapBMax" => 300.0,
                "mapBSteps" => 100,
                "mapMaxPeriod" => 10,
                "mapPrecision" => 1e-3,
                "mapIterations" => 180,
                "solver" => "tsit5"
            )
        ))
    end

    push!(presets, Dict(
        "id" => "$(model_id)-bf-cequal-article",
        "label" => "Bifurcation diagram: C1=C2 sweep",
        "description" => "Equal-capacitance brute-force sweep, varying C1 and locking C2 to the same value over 30–60 nF.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => shared_params,
            "bifurcationParam" => "C1",
            "linkedBifurcationParams" => ["C2"],
            "paramMin" => 30e-9,
            "paramMax" => 60e-9,
            "bfSteps" => 100,
            "bfIterations" => 150,
            "bfTransient" => 100,
            "solver" => "tsit5"
        )
    ))

    if !dynamic_beta
        pushfirst!(presets, Dict(
            "id" => "$(model_id)-bf-beta-article",
            "label" => "Bifurcation diagram: β sweep",
            "description" => "Direct β bifurcation diagram at fixed C1=C2=40 nF, V1=V2=5 V.",
            "analysisType" => "brute_force",
            "runConfig" => Dict(
                "analysisParams" => shared_params,
                "bifurcationParam" => "beta",
                "paramMin" => 100.0,
                "paramMax" => 300.0,
                "bfSteps" => 120,
                "bfIterations" => 180,
                "bfTransient" => 120,
                "solver" => "tsit5"
            )
        ))
    end

    if model_id == "colpitts_simple"
        push!(presets, _colpitts_simple_phase_document_preset())
    end

    # Skeleton preset (all models): a single Newton search at the validated
    # continuation seed point, reusing the continuation config's section box.
    push!(presets, Dict(
        "id" => "$(model_id)-skeleton-period1",
        "label" => "Skeleton: period-1 orbit at the continuation seed",
        "description" => "Newton-Raphson skeleton search for the period-1 Poincaré fixed point at the validated continuation seed ($(continuation_run_config["bifurcationParam"]) = $(continuation_run_config["skeletonParam"])), reusing the continuation preset's section search box.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => continuation_run_config["analysisParams"],
            "bifurcationParam" => continuation_run_config["bifurcationParam"],
            "skeletonParam" => continuation_run_config["skeletonParam"],
            "periods" => [1],
            "nInitial" => 6,
            "tol" => 1e-5,
            "maxIter" => 60,
            "fdStep" => 1e-6,
            "solver" => "tsit5",
            "searchMin" => continuation_run_config["searchMin"],
            "searchMax" => continuation_run_config["searchMax"]
        )
    ))

    # Phase portrait for the exponential / dynamic-β models near the chaotic end
    # of the V1=V2 voltage cascade. The simple model has its own
    # phase-portrait preset above.
    if model_id != "colpitts_simple"
        phase_params = dynamic_beta ?
            Dict("C1" => 40e-9, "C2" => 40e-9, "V1" => 1.95, "V2" => 1.95) :
            Dict("C1" => 40e-9, "C2" => 40e-9, "beta" => 265.0, "V1" => 1.95, "V2" => 1.95)
        push!(presets, Dict(
            "id" => "$(model_id)-phase-chaotic",
            "label" => "Phase portrait: chaotic attractor (V1=V2≈1.95)",
            "description" => "Colpitts attractor near the chaotic end of the V1=V2 voltage cascade (V1=V2=1.95 V, C1=C2=40 nF), integrated over the LC timescale (≈12 µs return) and showing the last 10% of the trajectory with up to 20 Poincaré crossings.",
            "analysisType" => "phase_portrait",
            "runConfig" => Dict(
                "analysisParams" => phase_params,
                "solver" => "tsit5",
                "phaseTimeStart" => 0.0,
                "phaseTimeStop" => 0.01,
                "phaseTailFraction" => 0.1,
                "phasePoincareCrossings" => 20,
                "phaseMaxSavedPoints" => 0,
                "reltol" => 1e-7,
                "abstol" => 1e-7
            )
        ))
    end

    return presets
end

# ──────────────────────────────────────────────────────────────────────────────
# Ikeda map presets
#
# All parameter windows below are taken from / consistent with:
#   K. Ikeda, Opt. Commun. 30 (1979) 257; Ikeda–Daido–Akimoto, Phys. Rev.
#   Lett. 45 (1980) 709; Hammel–Jones–Moloney, J. Opt. Soc. Am. B 2 (1985) 552.
# The (a, b) = (0.4, 6) phase-law constants are the standard ones used in the
# 1985 paper and reproduced throughout the chaos literature (e.g. Sprott,
# *Chaos and Time-Series Analysis*, OUP 2003).
# ──────────────────────────────────────────────────────────────────────────────

function _ikeda_default_run_config()
    Dict(
        "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
        "bifurcationParam" => "u",
        "paramMin" => 0.5,
        "paramMax" => 0.95,
        "periods" => [1, 2, 4],
        "skeletonParams" => [0.55, 0.7, 0.85],
        "skeletonParam" => 0.85,
        "bfSteps" => 140,
        "bfIterations" => 260,
        "bfTransient" => 200,
        "nInitial" => 8,
        "solver" => "auto",
        "ds" => 0.01,
        "dsmax" => 0.04,
        "dsmin" => 1e-6,
        "maxSteps" => 400,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 40,
        "tol" => 1e-10,
        "maxIter" => 60,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 3,
        "reuseNeighborSeeds" => false,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.2,
        "searchMin" => [-1.0, -2.5],
        "searchMax" => [2.0, 1.0]
    )
end

function _ikeda_continuation_preset()
    cfg = _ikeda_default_run_config()
    cfg["paramMin"] = 0.3
    cfg["paramMax"] = 0.75
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [0.55]
    cfg["skeletonParam"] = 0.55
    Dict(
        "id" => "ikeda-continuation-period1",
        "label" => "Continuation: period-1 fixed point in u",
        "description" => "Pseudo-arclength continuation of the period-1 Ikeda fixed point across u ∈ [0.3, 0.75], from the stable regime into the first Neimark–Sacker / period-doubling region.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _ikeda_atlas_preset()
    base = _ikeda_default_run_config()
    base["paramMin"] = 0.3
    base["paramMax"] = 0.7
    base["periods"] = [1]
    base["bfSteps"] = 32
    base["bfIterations"] = 200
    base["bfTransient"] = 150
    base["maxBranchesPerPeriod"] = 1
    base["reuseNeighborSeeds"] = false
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 18,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "ikeda-atlas-period1-window",
        "label" => "Branch atlas: period-1 window",
        "description" => "Conservative atlas preset for the stable Ikeda fixed-point window u ∈ [0.3, 0.7], intended as a reliable first atlas run before the cascade.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _ikeda_brute_force_preset()
    Dict(
        "id" => "ikeda-bf-cascade",
        "label" => "Bifurcation diagram: u cascade",
        "description" => "Direct brute-force diagram of the period-doubling cascade in u with the canonical (a, b) = (0.4, 6) phase law (Hammel–Jones–Moloney 1985).",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "bifurcationParam" => "u",
            "paramMin" => 0.5,
            "paramMax" => 0.95,
            "bfSteps" => 220,
            "bfIterations" => 300,
            "bfTransient" => 250
        )
    )
end

function _ikeda_skeleton_preset()
    Dict(
        "id" => "ikeda-skeleton-multi",
        "label" => "Skeleton: low-period orbits at u=0.85",
        "description" => "Newton-Raphson skeleton search at u = 0.85, covering period-1, period-2 and period-4 orbits inside the chaotic region.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "bifurcationParam" => "u",
            "skeletonParam" => 0.85,
            "periods" => [1, 2, 4],
            "nInitial" => 14,
            "tol" => 1e-10,
            "maxIter" => 80,
            "fdStep" => 1e-6,
            "searchMin" => [-1.0, -2.5],
            "searchMax" => [2.0, 1.0]
        )
    )
end

function _ikeda_basins_preset()
    Dict(
        "id" => "ikeda-basins-multistable",
        "label" => "Basins: coexisting attractors at u=0.85",
        "description" => "Basin-of-attraction map of the Ikeda multistable regime at u = 0.85 over (x, y) ∈ [-1, 2] × [-2.5, 1]. The stable period-1 fixed point (labelled 1 in the map) coexists with the chaotic attractor (labelled 0 because the brute-force period detector does not classify aperiodic orbits). See Hammel–Jones–Moloney 1985 for the documented multistability in this parameter range.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "bifurcationParam" => "u",
            "basinsBifParam" => 0.85,
            "basinsMaxPeriod" => 8,
            "basinsPrecision" => 1e-4,
            "gridXMin" => -1.0,
            "gridXMax" => 2.0,
            "gridXSteps" => 80,
            "gridYMin" => -2.5,
            "gridYMax" => 1.0,
            "gridYSteps" => 80
        )
    )
end

function _ikeda_bif_map_preset()
    Dict(
        "id" => "ikeda-map-u-b",
        "label" => "Bifurcation map: (u, b) at a=0.4",
        "description" => "Two-parameter periodicity map sweeping the loss u against the phase-law denominator b, with a = 0.4 held fixed.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("u" => 0.85, "a" => 0.4, "b" => 6.0),
            "mapAParam" => "u",
            "mapBParam" => "b",
            "mapAMin" => 0.4,
            "mapAMax" => 0.95,
            "mapASteps" => 80,
            "mapBMin" => 4.0,
            "mapBMax" => 8.0,
            "mapBSteps" => 80,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 220
        )
    )
end

function _ikeda_presets()
    [
        _ikeda_atlas_preset(),
        _ikeda_continuation_preset(),
        _ikeda_brute_force_preset(),
        _ikeda_skeleton_preset(),
        _ikeda_basins_preset(),
        _ikeda_bif_map_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Rössler oscillator presets
#
# Canonical reference for the cascade values of c at (a, b) = (0.2, 0.2):
#   O. E. Rössler, Phys. Lett. A 57 (1976) 397.
# The progression "c ≈ 2.5 / 3.5 / 4.0 / 4.23 / 4.6 / 5.7"
# (period-1 → 2 → 4 → chaos onset → period-3 window → developed chaos)
# is documented across Strogatz (2015) and Sprott (2003).
# Poincaré section y = 0 upward, projecting onto (x, z), is the textbook choice.
# ──────────────────────────────────────────────────────────────────────────────

function _rossler_default_run_config()
    Dict(
        "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
        "bifurcationParam" => "c",
        "paramMin" => 2.0,
        "paramMax" => 6.0,
        "periods" => [1, 2, 4],
        "skeletonParams" => [2.5, 3.5, 4.0, 5.7],
        "skeletonParam" => 5.7,
        "highPeriodSplitAt" => 2,
        "highPeriodSkeletons" => [5.7],
        "bfSteps" => 120,
        "bfIterations" => 200,
        "bfTransient" => 150,
        "nInitial" => 6,
        "solver" => "tsit5",
        "ds" => 0.01,
        "dsmax" => 0.04,
        "dsmin" => 1e-6,
        "maxSteps" => 400,
        "newtonTol" => 1e-8,
        "newtonMaxIter" => 30,
        "tol" => 1e-6,
        "maxIter" => 40,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => true,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.5,
        # The Poincaré section y = 0 with direction = :up samples the orbit at
        # the x > 0 side of the y-zero plane (since dy/dt = x + a·y so upward
        # crossing requires x > 0). At c = 2.5 the period-1 sits at (4.58, 1.53);
        # the chaotic attractor extends to roughly x ∈ [4, 10] and z ∈ [0.3, 6].
        "searchMin" => [3.0, 0.2],
        "searchMax" => [11.0, 7.0]
    )
end

function _rossler_continuation_preset()
    cfg = _rossler_default_run_config()
    cfg["paramMin"] = 2.0
    cfg["paramMax"] = 3.0
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [2.5]
    cfg["skeletonParam"] = 2.5
    cfg["maxBranchesPerPeriod"] = 1
    Dict(
        "id" => "rossler-continuation-period1",
        "label" => "Continuation: period-1 limit cycle in c",
        "description" => "Pseudo-arclength continuation of the Poincaré period-1 fixed point across c ∈ [2.0, 3.0] at (a, b) = (0.2, 0.2), entirely inside the pre-cascade stable window.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _rossler_atlas_preset()
    base = _rossler_default_run_config()
    base["paramMin"] = 2.0
    base["paramMax"] = 3.0
    base["periods"] = [1]
    base["bfSteps"] = 24
    base["bfIterations"] = 140
    base["bfTransient"] = 110
    base["nInitial"] = 4
    base["ds"] = 0.005
    base["dsmax"] = 0.02
    base["maxSteps"] = 200
    base["maxBranchesPerPeriod"] = 1
    base["reuseNeighborSeeds"] = true
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 16,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "rossler-atlas-period1-window",
        "label" => "Branch atlas: period-1 window",
        "description" => "Conservative atlas preset over c ∈ [2.0, 3.0] at (a, b) = (0.2, 0.2), staying in the pre-cascade period-1 window for a reliable first atlas run.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _rossler_brute_force_preset()
    Dict(
        "id" => "rossler-bf-cascade",
        "label" => "Bifurcation diagram: c cascade",
        "description" => "Poincaré-section brute-force diagram across c ∈ [2.0, 6.0] at (a, b) = (0.2, 0.2). Designed to render the textbook period-doubling cascade and the period-3 window near c ≈ 4.6.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
            "bifurcationParam" => "c",
            "paramMin" => 2.0,
            "paramMax" => 6.0,
            "bfSteps" => 180,
            "bfIterations" => 260,
            "bfTransient" => 200,
            "solver" => "tsit5"
        )
    )
end

function _rossler_skeleton_preset()
    Dict(
        "id" => "rossler-skeleton-stable-p1",
        "label" => "Skeleton: stable period-1 orbit at c=2.5",
        "description" => "Newton-Raphson skeleton search at c = 2.5, just before the first period-doubling. With the y = 0 upward-direction Poincaré section the period-1 fixed point sits at (x, z) ≈ (4.58, 1.53) (the upward crossings happen on the x > 0 side because dy/dt = x at y = 0), well within Newton's basin of convergence and reliably found from a coarse seed grid. Deeper into the cascade (c ≳ 3.0) the period-1 becomes unstable and Newton on the Poincaré return map gets unreliable for the period-1 / period-N case; the overlay and atlas presets handle that range via continuation from this stable seed.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 2.5),
            "bifurcationParam" => "c",
            "skeletonParam" => 2.5,
            "periods" => [1],
            "nInitial" => 6,
            "tol" => 1e-8,
            "maxIter" => 50,
            "fdStep" => 1e-6,
            "solver" => "tsit5",
            "searchMin" => [3.5, 0.8],
            "searchMax" => [6.0, 2.5]
        )
    )
end

function _rossler_phase_portrait_preset()
    Dict(
        "id" => "rossler-phase-canonical",
        "label" => "Phase portrait: canonical chaotic attractor",
        "description" => "Single-scroll Rössler attractor at the textbook (a, b, c) = (0.2, 0.2, 5.7), integrated long enough to settle onto the attractor; retains the last 30 Poincaré crossings.",
        "analysisType" => "phase_portrait",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
            "solver" => "tsit5",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 400.0,
            "phaseTailFraction" => 0.5,
            "phasePoincareCrossings" => 30,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-8,
            "abstol" => 1e-8
        )
    )
end

function _rossler_bif_map_preset()
    Dict(
        "id" => "rossler-map-c-a",
        "label" => "Bifurcation map: (c, a) at b=0.2",
        "description" => "Two-parameter periodicity map sweeping c against a with b = 0.2 fixed. The bottom of the panel (small a) is mostly periodic; the upper-right corner is the developed chaotic regime.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.2, "b" => 0.2, "c" => 5.7),
            "mapAParam" => "c",
            "mapBParam" => "a",
            "mapAMin" => 2.0,
            "mapAMax" => 6.0,
            "mapASteps" => 60,
            "mapBMin" => 0.05,
            "mapBMax" => 0.4,
            "mapBSteps" => 60,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-3,
            "mapIterations" => 200,
            "solver" => "tsit5"
        )
    )
end

function _rossler_presets()
    [
        _rossler_atlas_preset(),
        _rossler_continuation_preset(),
        _rossler_brute_force_preset(),
        _rossler_skeleton_preset(),
        _rossler_phase_portrait_preset(),
        _rossler_bif_map_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Memristive diode-bridge BPF chaotic circuit presets (Xu et al. 2017).
# Primary bifurcation parameter is a = R²C/L (tiny absolute scale, so ds /
# signatureParamTol are scaled down accordingly). Documented regimes at the
# typical (c, k) = (6.02e-6, 0.05) with IC (0, 0.01, 0): period-1 a≈0.014,
# period-2 a≈0.022, chaos (spiral) a≈0.028, period-3 window a≈0.031. The system
# is stiff near the origin so presets use the stiff-aware "auto" solver. The
# y = 0 (upward) Poincaré section maps the period-1 orbit to (x, z) ≈ (−4.0,
# 0.544).
# References: Xu, Zhang, Wang, Wu & Bao, Math. Probl. Eng. 2017:2461964,
# doi:10.1155/2017/2461964; Bao, Wang, Xu, Wu & Hu, IEEE TCAS-II 64(8):977
# (2017), doi:10.1109/TCSII.2017.2710953.
# ──────────────────────────────────────────────────────────────────────────────

function _mdb_default_run_config()
    Dict(
        "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
        "bifurcationParam" => "a",
        "paramMin" => 0.001,
        "paramMax" => 0.1,
        "periods" => [1, 2, 3],
        "skeletonParams" => [0.014, 0.022, 0.031],
        "skeletonParam" => 0.014,
        "highPeriodSplitAt" => 2,
        "highPeriodSkeletons" => [0.031],
        "bfSteps" => 160,
        "bfIterations" => 160,
        "bfTransient" => 110,
        "nInitial" => 8,
        "solver" => "auto",
        "ds" => 0.0003,
        "dsmax" => 0.001,
        "dsmin" => 1e-8,
        "maxSteps" => 500,
        "newtonTol" => 1e-8,
        "newtonMaxIter" => 30,
        "tol" => 1e-7,
        "maxIter" => 50,
        "fdStep" => 1e-6,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => true,
        "signatureParamTol" => 2e-4,
        "signatureStateTol" => 0.3,
        # Section keeps (x, z); the attractor spans x ∈ [-7, 7], z ∈ [0, 1.8].
        "searchMin" => [-7.0, 0.0],
        "searchMax" => [7.0, 1.8]
    )
end

function _mdb_atlas_preset()
    base = _mdb_default_run_config()
    base["paramMin"] = 0.012
    base["paramMax"] = 0.033
    base["periods"] = [1, 2, 3]
    base["bfSteps"] = 28
    base["bfIterations"] = 150
    base["bfTransient"] = 110
    base["nInitial"] = 6
    base["ds"] = 0.0002
    base["dsmax"] = 0.0008
    base["maxSteps"] = 300
    base["maxBranchesPerPeriod"] = 1
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 22,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "mdb-atlas-period-windows",
        "label" => "Branch atlas: period-1/2/3 windows",
        "description" => "Atlas over a ∈ [0.012, 0.033] at (c, k) = (6.02e-6, 0.05). Brute-force reconnaissance discovers the period-1 (a≈0.014), period-2 (a≈0.022) and period-3 (a≈0.031) windows of the route to chaos and seeds continuation on each. Uses the stiff-aware auto solver.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _mdb_continuation_preset()
    cfg = _mdb_default_run_config()
    cfg["paramMin"] = 0.011
    cfg["paramMax"] = 0.0145
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [0.014]
    cfg["skeletonParam"] = 0.014
    cfg["highPeriodSkeletons"] = Float64[]
    cfg["maxBranchesPerPeriod"] = 1
    Dict(
        "id" => "mdb-continuation-period1",
        "label" => "Continuation: period-1 limit cycle in a",
        "description" => "Pseudo-arclength continuation of the Poincaré period-1 fixed point across a ∈ [0.011, 0.0145] at (c, k) = (6.02e-6, 0.05), inside the stable period-1 window just below the first period-doubling.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _mdb_brute_force_preset()
    Dict(
        "id" => "mdb-bf-a-route",
        "label" => "Bifurcation diagram: a route to chaos",
        "description" => "Poincaré-section brute-force diagram across a ∈ [0.001, 0.1] at (c, k) = (6.02e-6, 0.05), reproducing the Xu et al. (2017) Fig. 5 bifurcation diagram: period, period-doubling, chaos (a ∈ [0.025, 0.056]), the period-3 window near a ≈ 0.031, and the second bifurcation region beyond a ≈ 0.056.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "bifurcationParam" => "a",
            "paramMin" => 0.001,
            "paramMax" => 0.1,
            "bfSteps" => 200,
            "bfIterations" => 150,
            "bfTransient" => 110,
            "solver" => "auto"
        )
    )
end

function _mdb_skeleton_preset()
    Dict(
        "id" => "mdb-skeleton-period1",
        "label" => "Skeleton: period-1 limit cycle at a=0.014",
        "description" => "Newton-Raphson skeleton search at a = 0.014, where the Poincaré period-1 fixed point sits at (x, z) ≈ (−4.0, 0.544) and is reliably found from a coarse seed grid. Deeper into the cascade the period-1 orbit becomes unstable and Newton on the Poincaré return map gets unreliable; the atlas preset handles that range via continuation from this stable seed.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.014, "c" => 6.02e-6, "k" => 0.05),
            "bifurcationParam" => "a",
            "skeletonParam" => 0.014,
            "periods" => [1],
            "nInitial" => 8,
            "tol" => 1e-7,
            "maxIter" => 50,
            "fdStep" => 1e-6,
            "solver" => "auto",
            "searchMin" => [-7.0, 0.0],
            "searchMax" => [7.0, 1.8]
        )
    )
end

function _mdb_phase_portrait_preset()
    Dict(
        "id" => "mdb-phase-chaotic",
        "label" => "Phase portrait: spiral chaotic attractor (a=0.028)",
        "description" => "Spiral chaotic attractor at a = 0.028, (c, k) = (6.02e-6, 0.05), the single-scroll regime of Xu et al. Fig. 6(e). Integrated with the stiff-aware auto solver long enough to settle onto the attractor; retains the last 30 Poincaré (y = 0) crossings.",
        "analysisType" => "phase_portrait",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "solver" => "auto",
            "phaseTimeStart" => 0.0,
            "phaseTimeStop" => 2500.0,
            "phaseTailFraction" => 0.5,
            "phasePoincareCrossings" => 30,
            "phaseMaxSavedPoints" => 0,
            "reltol" => 1e-8,
            "abstol" => 1e-8
        )
    )
end

function _mdb_bif_map_preset()
    Dict(
        "id" => "mdb-map-a-k",
        "label" => "Bifurcation map: (a, k) periodicity",
        "description" => "Two-parameter periodicity map sweeping a = R²C/L against the BPF feedback ratio k = R_i/R_f at fixed c = 6.02e-6. Reveals how the period/chaos structure of the a-route shifts with the filter gain. Uses the stiff-aware auto solver.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "mapAParam" => "a",
            "mapBParam" => "k",
            "mapAMin" => 0.001,
            "mapAMax" => 0.08,
            "mapASteps" => 44,
            "mapBMin" => 0.02,
            "mapBMax" => 0.08,
            "mapBSteps" => 32,
            "mapMaxPeriod" => 6,
            "mapPrecision" => 1e-3,
            "mapIterations" => 90,
            "solver" => "auto"
        )
    )
end

function _mdb_neighbor_preview_preset()
    Dict(
        "id" => "mdb-map-a-k-neighbor-preview",
        "label" => "Bifurcation map preview: (a, k) neighbour continuation",
        "description" => "Traversal-dependent preview of the (a, k) periodicity map using neighbour-seeded accelerated continuation with deterministic 4×4 tiles. Validated on threaded smoke benchmarks as a much faster exploratory branch-following view than the fixed-seed map, but it should not be interpreted as identical to the fixed-initial-condition classification in multistable regions.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.028, "c" => 6.02e-6, "k" => 0.05),
            "mapAParam" => "a",
            "mapBParam" => "k",
            "mapAMin" => 0.001,
            "mapAMax" => 0.08,
            "mapASteps" => 44,
            "mapBMin" => 0.02,
            "mapBMax" => 0.08,
            "mapBSteps" => 32,
            "mapMaxPeriod" => 6,
            "mapPrecision" => 1e-3,
            "mapIterations" => 90,
            "mapSeedMode" => "neighbor_accelerated",
            "mapNeighborTransient" => 10,
            "mapNeighborTileSizeA" => 4,
            "mapNeighborTileSizeB" => 4,
            "mapGridCache" => false,
            "solver" => "auto"
        )
    )
end

function _mdb_basins_preset()
    Dict(
        "id" => "mdb-basins-multistable",
        "label" => "Basins: coexisting limit cycles (a=0.0155)",
        "description" => "Initial-condition basin map at a = 0.0155, (c, k) = (6.02e-6, 0.05), a multistable regime where period-1 and period-3 limit cycles coexist (Xu et al. Fig. 8). Grid over the (v_C1, v_C2) = (x, y) initial plane ∈ [-1.5, 1.5]² with i_L(0) = 0; each initial condition is integrated with the stiff-aware auto solver and classified by its Poincaré return-map period. The two colours are the two basins.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("a" => 0.0155, "c" => 6.02e-6, "k" => 0.05),
            "bifurcationParam" => "a",
            "basinsBifParam" => 0.0155,
            "basinsMaxPeriod" => 6,
            "basinsPrecision" => 1e-3,
            "bfIterations" => 120,
            "gridXMin" => -1.5,
            "gridXMax" => 1.5,
            "gridXSteps" => 50,
            "gridYMin" => -1.5,
            "gridYMax" => 1.5,
            "gridYSteps" => 50,
            "solver" => "auto"
        )
    )
end

function _mdb_presets()
    [
        _mdb_atlas_preset(),
        _mdb_continuation_preset(),
        _mdb_brute_force_preset(),
        _mdb_skeleton_preset(),
        _mdb_phase_portrait_preset(),
        _mdb_basins_preset(),
        _mdb_bif_map_preset(),
        _mdb_neighbor_preview_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Voltage-mode (regular-sampled) PWM buck converter presets
#
# Bifurcation parameter is the proportional loop gain. At the default circuit
# (E = 24 V, Vref = 11.3 V, R = 22 Ω, L = 20 mH, C = 47 µF, T = 400 µs, ramp
# [3.8, 8.2]) the regulated period-1 fixed point is stable for gain ≲ 1.46 with
# a *complex-conjugate* multiplier pair whose magnitude rises toward 1; at
# gain ≈ 1.46 it crosses the unit circle in a Neimark–Sacker (torus-birth)
# bifurcation, after which the dynamics are quasiperiodic with mode-locked
# windows (e.g. gain ≈ 1.8) and chaos. Because the multiplier sits close to the
# unit circle just below the bifurcation, the closed-loop transient is long
# (thousands of switching periods), so every preset uses a large transient.
#
# References: Deane–Hamill, IEEE PESC (1990), doi:10.1109/PESC.1990.131228;
# Yuan–Banerjee–Ott–Yorke, IEEE TCAS-I 45(7):707 (1998),
# doi:10.1109/81.703837; Banerjee & Verghese (eds.), "Nonlinear Phenomena in
# Power Electronics", IEEE Press (2001), ch. 5.
# ──────────────────────────────────────────────────────────────────────────────

function _buck_vm_default_run_config()
    Dict(
        "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
        "bifurcationParam" => "gain",
        "paramMin" => 1.0,
        "paramMax" => 2.4,
        "periods" => [1, 2, 3, 4, 5],
        "skeletonParams" => [1.1, 1.2, 1.3],
        "skeletonParam" => 1.2,
        "bfSteps" => 160,
        "bfIterations" => 4080,
        "bfTransient" => 4000,
        "nInitial" => 10,
        "solver" => "auto",
        "ds" => 0.01,
        "dsmax" => 0.04,
        "dsmin" => 1e-5,
        "maxSteps" => 400,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 35,
        "tol" => 1e-10,
        "maxIter" => 60,
        "fdStep" => 1e-7,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => false,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.2,
        "searchMin" => [5.0, 0.2],
        "searchMax" => [10.0, 0.4]
    )
end

function _buck_vm_atlas_preset()
    base = _buck_vm_default_run_config()
    base["paramMin"] = 1.0
    base["paramMax"] = 1.44
    base["periods"] = [1]
    base["bfSteps"] = 20
    base["bfIterations"] = 4040
    base["bfTransient"] = 4000
    base["maxBranchesPerPeriod"] = 1
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 16,
        "atlasReconPrecision" => 1e-4,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "buck_vm-atlas-period1-window",
        "label" => "Branch atlas: regulated period-1 window",
        "description" => "Conservative atlas preset over the stable regulated window gain ∈ [1.0, 1.44], just below the Neimark–Sacker bifurcation. Uses a large brute-force transient (4000 periods) because convergence is slow near the bifurcation.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _buck_vm_continuation_preset()
    cfg = _buck_vm_default_run_config()
    cfg["paramMin"] = 1.0
    cfg["paramMax"] = 1.44
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [1.2]
    cfg["skeletonParam"] = 1.2
    cfg["maxBranchesPerPeriod"] = 1
    Dict(
        "id" => "buck_vm-continuation-period1",
        "label" => "Continuation: regulated period-1 branch in gain",
        "description" => "Pseudo-arclength continuation of the regulated period-1 fixed point across loop gain ∈ [1.0, 1.44], inside the stable window up to the Neimark–Sacker bifurcation near gain ≈ 1.46.",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _buck_vm_brute_force_preset()
    Dict(
        "id" => "buck_vm-bf-neimark-sacker",
        "label" => "Bifurcation diagram: gain sweep (Neimark–Sacker route)",
        "description" => "Direct brute-force diagram across loop gain ∈ [1.0, 2.4] at E = 24 V. Renders the regulated period-1 region, the Neimark–Sacker bifurcation near gain ≈ 1.46, and the quasiperiodic torus with mode-locked windows (e.g. near gain ≈ 1.8) beyond it. Uses a 4000-period transient because the closed-loop multiplier sits near the unit circle.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
            "bifurcationParam" => "gain",
            "paramMin" => 1.0,
            "paramMax" => 2.4,
            "bfSteps" => 220,
            "bfIterations" => 4120,
            "bfTransient" => 4000
        )
    )
end

function _buck_vm_skeleton_preset()
    Dict(
        "id" => "buck_vm-skeleton-period1",
        "label" => "Skeleton: regulated period-1 at gain=1.2",
        "description" => "Newton-Raphson skeleton search at gain = 1.2, E = 24, where the regulated period-1 fixed point near (v, i) ≈ (7.05, 0.27) is stable (complex multiplier |λ| ≈ 0.96) and reliably found from a coarse seed grid. Newton does not need the long transient that the iterate-and-settle analyses require.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
            "bifurcationParam" => "gain",
            "skeletonParam" => 1.2,
            "periods" => [1],
            "nInitial" => 8,
            "tol" => 1e-10,
            "maxIter" => 60,
            "searchMin" => [5.0, 0.2],
            "searchMax" => [10.0, 0.4]
        )
    )
end

function _buck_vm_basins_preset()
    Dict(
        "id" => "buck_vm-basins-multistable",
        "label" => "Basins: coexisting attractors (E=32, gain=1.45)",
        "description" => "Basin-of-attraction map at E = 32 V, gain = 1.45, a multistable regime where period-1 through period-6 attractors coexist (verified with a 4000-period settle). Initial-condition grid over (v, i) ∈ [4, 14] × [0.05, 0.55]; each point is iterated 4000 periods before its attractor period is classified.",
        "analysisType" => "basins",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 32.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.45),
            "bifurcationParam" => "gain",
            "basinsBifParam" => 1.45,
            "basinsMaxPeriod" => 8,
            "basinsPrecision" => 1e-4,
            "bfIterations" => 4000,
            "gridXMin" => 4.0,
            "gridXMax" => 14.0,
            "gridXSteps" => 80,
            "gridYMin" => 0.05,
            "gridYMax" => 0.55,
            "gridYSteps" => 80
        )
    )
end

function _buck_vm_bif_map_preset()
    Dict(
        "id" => "buck_vm-map-gain-E",
        "label" => "Bifurcation map: (gain, E) Neimark–Sacker boundary",
        "description" => "Two-parameter periodicity map sweeping loop gain against input voltage E at fixed R = 22 Ω, Vref = 11.3 V. The lower band (gain ≲ 1.46) is the regulated period-1 region; above it the Neimark–Sacker boundary gives way to quasiperiodic (period-0) and mode-locked behaviour. Uses 4000 iterations per grid point for settling.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("E" => 24.0, "Vref" => 11.3, "R" => 22.0, "gain" => 1.2),
            "mapAParam" => "gain",
            "mapBParam" => "E",
            "mapAMin" => 1.0,
            "mapAMax" => 2.4,
            "mapASteps" => 56,
            "mapBMin" => 12.0,
            "mapBMax" => 36.0,
            "mapBSteps" => 56,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-4,
            "mapIterations" => 4000
        )
    )
end

function _buck_vm_presets()
    [
        _buck_vm_atlas_preset(),
        _buck_vm_continuation_preset(),
        _buck_vm_brute_force_preset(),
        _buck_vm_skeleton_preset(),
        _buck_vm_basins_preset(),
        _buck_vm_bif_map_preset()
    ]
end

# ──────────────────────────────────────────────────────────────────────────────
# Peak-current-mode boost converter presets. The peak-current boost (Sc = 0) is
# a clean *monostable* period-doubling cascade — no coexisting attractors were
# found across (Iref, R, Sc), so basins is intentionally not offered. Period
# detection is relative-scaled (`_detect_period` divides by the orbit norm), so
# the wide voltage swing is fine; only the absolute branch-dedup tolerance
# `signatureStateTol` was bumped for scale.
# References: Tse & di Bernardo, Proc. IEEE 90(5):768 (2002),
# doi:10.1109/JPROC.2002.1015011; El Aroudi et al., IEEE TCAS-I 46(11):1374
# (1999), doi:10.1109/81.802837; Chan & Tse, IEEE TCAS-I 44(12):1129 (1997),
# doi:10.1109/81.645151.
# ──────────────────────────────────────────────────────────────────────────────

function _boost_default_run_config()
    Dict(
        "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
        "bifurcationParam" => "Iref",
        "paramMin" => 0.5,
        "paramMax" => 5.0,
        "periods" => [1, 2, 4],
        "skeletonParams" => [1.0, 1.2, 1.5],
        "skeletonParam" => 1.2,
        "bfSteps" => 240,
        "bfIterations" => 2400,
        "bfTransient" => 2000,
        "nInitial" => 10,
        "solver" => "auto",
        "ds" => 0.01,
        "dsmax" => 0.05,
        "dsmin" => 1e-5,
        "maxSteps" => 400,
        "newtonTol" => 1e-10,
        "newtonMaxIter" => 35,
        "tol" => 1e-10,
        "maxIter" => 60,
        "fdStep" => 1e-7,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => false,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.75,
        "searchMin" => [5.0, 0.2],
        "searchMax" => [30.0, 3.5]
    )
end

function _boost_atlas_preset()
    base = _boost_default_run_config()
    base["paramMin"] = 0.5
    base["paramMax"] = 2.6
    base["periods"] = [1, 2, 4]
    base["bfSteps"] = 40
    base["bfIterations"] = 2400
    base["bfTransient"] = 2000
    base["maxBranchesPerPeriod"] = 1
    run_config = _atlas_run_config(base; overrides=Dict(
        "atlasReconSteps" => 24,
        "atlasReconPrecision" => 1e-4,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false
    ))
    Dict(
        "id" => "boost-atlas-pd-cascade",
        "label" => "Branch atlas: period-doubling cascade in Iref",
        "description" => "Atlas over the peak-current reference Iref ∈ [0.5, 2.6] with slope compensation off (Sc = 0). Brute-force reconnaissance discovers the period-1, period-2 and period-4 windows of the current-mode subharmonic cascade and seeds continuation on each.",
        "analysisType" => "atlas",
        "runConfig" => run_config
    )
end

function _boost_continuation_preset()
    cfg = _boost_default_run_config()
    cfg["paramMin"] = 0.5
    cfg["paramMax"] = 1.7
    cfg["periods"] = [1]
    cfg["skeletonParams"] = [1.2]
    cfg["skeletonParam"] = 1.2
    cfg["maxBranchesPerPeriod"] = 1
    cfg["searchMin"] = [8.0, 0.3]
    cfg["searchMax"] = [22.0, 1.6]
    Dict(
        "id" => "boost-continuation-period1",
        "label" => "Continuation: regulated period-1 branch in Iref",
        "description" => "Pseudo-arclength continuation of the period-1 (one-pulse-per-clock) fixed point across Iref ∈ [0.5, 1.7], the stable current-mode window up to the first period-doubling near Iref ≈ 1.75 (duty ratio crossing 1/2).",
        "analysisType" => "continuation",
        "runConfig" => cfg
    )
end

function _boost_brute_force_preset()
    Dict(
        "id" => "boost-bf-pd-cascade",
        "label" => "Bifurcation diagram: Iref sweep (period-doubling cascade)",
        "description" => "Direct brute-force diagram across the peak-current reference Iref ∈ [0.5, 5.0] at E = 10 V, R = 20 Ω, no slope compensation. Renders the period-1 region, the period-doubling cascade (period-2 near Iref ≈ 1.75, period-4 near Iref ≈ 2.4), the chaotic band beyond Iref ≈ 2.7, and the period-3 window near Iref ≈ 4.8.",
        "analysisType" => "brute_force",
        "runConfig" => Dict(
            "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
            "bifurcationParam" => "Iref",
            "paramMin" => 0.5,
            "paramMax" => 5.0,
            "bfSteps" => 240,
            "bfIterations" => 2400,
            "bfTransient" => 2000
        )
    )
end

function _boost_skeleton_preset()
    Dict(
        "id" => "boost-skeleton-period1",
        "label" => "Skeleton: period-1 fixed point at Iref=1.2",
        "description" => "Newton-Raphson skeleton search at Iref = 1.2 (E = 10, R = 20, Sc = 0), where the period-1 fixed point near (V, I) ≈ (15.3, 0.89) is stable and reliably found from a coarse seed grid. Newton needs no transient, unlike the iterate-and-settle analyses.",
        "analysisType" => "skeleton",
        "runConfig" => Dict(
            "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
            "bifurcationParam" => "Iref",
            "skeletonParam" => 1.2,
            "periods" => [1],
            "nInitial" => 8,
            "tol" => 1e-10,
            "maxIter" => 60,
            "searchMin" => [8.0, 0.3],
            "searchMax" => [22.0, 1.6]
        )
    )
end

function _boost_bif_map_preset()
    Dict(
        "id" => "boost-map-iref-sc",
        "label" => "Bifurcation map: (Iref, Sc) slope-compensation stabilisation",
        "description" => "Two-parameter periodicity map sweeping the peak-current reference Iref against the slope-compensation rate Sc at fixed E = 10 V, R = 20 Ω. At Sc = 0 the Iref axis shows the full period-1 → 2 → 4 → chaos cascade; increasing Sc widens the period-1 region, the textbook stabilisation of the current-mode subharmonic instability. Uses 2000 iterations per grid point for settling.",
        "analysisType" => "bifurcation_map",
        "runConfig" => Dict(
            "analysisParams" => Dict("Iref" => 1.2, "E" => 10.0, "R" => 20.0, "Sc" => 0.0),
            "mapAParam" => "Iref",
            "mapBParam" => "Sc",
            "mapAMin" => 0.5,
            "mapAMax" => 4.5,
            "mapASteps" => 56,
            "mapBMin" => 0.0,
            "mapBMax" => 4000.0,
            "mapBSteps" => 56,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-4,
            "mapIterations" => 2000
        )
    )
end

function _boost_presets()
    [
        _boost_atlas_preset(),
        _boost_continuation_preset(),
        _boost_brute_force_preset(),
        _boost_skeleton_preset(),
        _boost_bif_map_preset()
    ]
end

"""
Return schema rows for the fourth-order Cuk/SEPIC constructor options.

Each row is an option descriptor consumed by the Configure panel: `name`,
`label`, `type`, numeric `default`/bounds/step, and a user-facing description.
Defaults are in SI units and match the source papers' component sets.
"""
function _fourth_order_converter_constructor_options(kind::Symbol)
    if kind === :cuk
        return Dict{String, Any}[
            Dict("name" => "Vin", "label" => "Vin", "type" => "float", "default" => 15.0, "min" => 1.0, "max" => 60.0, "step" => 0.5, "description" => "Input voltage used by the printed Cuk source parameter set."),
            Dict("name" => "L1", "label" => "L1", "type" => "float", "default" => 75e-3, "min" => 1e-6, "max" => 0.5, "step" => 1e-6, "description" => "Input inductance. Default follows the printed 75 mH source value."),
            Dict("name" => "L2", "label" => "L2", "type" => "float", "default" => 75e-3, "min" => 1e-6, "max" => 0.5, "step" => 1e-6, "description" => "Output-side inductance. Default follows the printed 75 mH source value."),
            Dict("name" => "rL1", "label" => "rL1", "type" => "float", "default" => 0.02, "min" => 0.0, "max" => 5.0, "step" => 0.001, "description" => "Series resistance of L1."),
            Dict("name" => "rL2", "label" => "rL2", "type" => "float", "default" => 0.02, "min" => 0.0, "max" => 5.0, "step" => 0.001, "description" => "Series resistance of L2."),
            Dict("name" => "C1", "label" => "C1", "type" => "float", "default" => 47e-6, "min" => 1e-9, "max" => 1e-3, "step" => 1e-9, "description" => "Energy-transfer capacitance."),
            Dict("name" => "C2", "label" => "C2", "type" => "float", "default" => 47e-6, "min" => 1e-9, "max" => 1e-3, "step" => 1e-9, "description" => "Output capacitance."),
            Dict("name" => "R", "label" => "R", "type" => "float", "default" => 10.0, "min" => 0.5, "max" => 200.0, "step" => 0.1, "description" => "Load resistance."),
            Dict("name" => "T", "label" => "T", "type" => "float", "default" => 50e-6, "min" => 0.1e-6, "max" => 1e-3, "step" => 0.1e-6, "description" => "Switching period. Default 50 µs (20 kHz).")
        ]
    elseif kind === :sepic
        return Dict{String, Any}[
            Dict("name" => "Vin", "label" => "Vin", "type" => "float", "default" => 24.0, "min" => 1.0, "max" => 80.0, "step" => 0.5, "description" => "Input voltage used by the SEPIC source parameter set."),
            Dict("name" => "L1", "label" => "L1", "type" => "float", "default" => 17.8e-6, "min" => 1e-6, "max" => 1e-3, "step" => 0.1e-6, "description" => "Input inductance."),
            Dict("name" => "L2", "label" => "L2", "type" => "float", "default" => 37e-6, "min" => 1e-6, "max" => 1e-3, "step" => 0.1e-6, "description" => "Second inductance."),
            Dict("name" => "rL1", "label" => "rL1", "type" => "float", "default" => 0.13, "min" => 0.0, "max" => 5.0, "step" => 0.001, "description" => "Series resistance of L1."),
            Dict("name" => "rL2", "label" => "rL2", "type" => "float", "default" => 0.019, "min" => 0.0, "max" => 5.0, "step" => 0.001, "description" => "Series resistance of L2."),
            Dict("name" => "C1", "label" => "C1", "type" => "float", "default" => 0.4e-6, "min" => 1e-9, "max" => 200e-6, "step" => 1e-9, "description" => "Energy-transfer capacitance."),
            Dict("name" => "C2", "label" => "C2", "type" => "float", "default" => 47e-6, "min" => 1e-9, "max" => 1e-3, "step" => 1e-9, "description" => "Output capacitance."),
            Dict("name" => "R", "label" => "R", "type" => "float", "default" => 10.0, "min" => 0.5, "max" => 200.0, "step" => 0.1, "description" => "Load resistance."),
            Dict("name" => "T", "label" => "T", "type" => "float", "default" => 2e-6, "min" => 0.1e-6, "max" => 100e-6, "step" => 0.1e-6, "description" => "Switching period. Default 2 µs (500 kHz).")
        ]
    end
    error("Unsupported fourth-order converter kind: $kind")
end

"""Return the constructor default pairs used by runtime system instantiation."""
function _fourth_order_converter_constructor_defaults(kind::Symbol)
    return Pair{String, Float64}[
        String(option["name"]) => Float64(option["default"])
        for option in _fourth_order_converter_constructor_options(kind)
    ]
end

"""
Return parameter help for the generated four-state converter maps.

With `sepic=true`, descriptions name the SEPIC source and published 5.25 A
flip; otherwise they name the Cuk source and the exact-map threshold observed
from its printed matrices. State order is `[vC2, iL2, vC1, iL1]` for both.
"""
function _fourth_order_converter_docs(; sepic::Bool=false)
    Dict(
        "Iref" => sepic ?
            "Peak sum-current reference iL1+iL2. The published SEPIC period-1 branch loses stability by a flip at Iref ≈ 5.25 A at the default component set." :
            "Peak sum-current reference iL1+iL2. The printed Cuk source equations give an exact-map first flip at Iref ≈ 3.0 A with the default component set.",
        "Vin" => sepic ? "Input supply voltage. Default 24 V from the SEPIC discrete-time source." :
                         "Input supply voltage. Default 15 V from the Cuk current-mode source.",
        "R" => "Load resistance. Sweeping it against Iref gives a useful operating-plane view of the period-doubling and border structure."
    )
end

"""
Return the default run configuration for Cuk/SEPIC catalog entries.

The config covers brute-force, continuation, atlas, skeleton, bifurcation-map,
Lyapunov, and derived basin/certificate fields. `sepic=true` switches to the
SEPIC source operating point and published first-flip window; false uses the
Cuk printed source matrices and component set.
"""
function _fourth_order_converter_default_run_config(; sepic::Bool=false)
    if sepic
        return Dict(
            "analysisParams" => Dict("Iref" => 5.25, "Vin" => 24.0, "R" => 10.0),
            "bifurcationParam" => "Iref",
            "paramMin" => 4.8,
            "paramMax" => 6.4,
            "periods" => [1, 2],
            "skeletonParams" => [5.0, 6.0],
            "skeletonParam" => 5.0,
            "initialPoint" => [22.0, 1.9, 26.0, 1.4],
            "mapInitialPoint" => [22.0, 1.9, 26.0, 1.4],
            "bfSteps" => 120,
            "bfIterations" => 800,
            "bfTransient" => 600,
            "nInitial" => 8,
            "solver" => "auto",
            "ds" => 0.01,
            "dsmax" => 0.04,
            "dsmin" => 1e-6,
            "maxSteps" => 500,
            "newtonTol" => 1e-9,
            "newtonMaxIter" => 40,
            "tol" => 1e-8,
            "maxIter" => 80,
            "fdStep" => 1e-7,
            "maxBranchesPerPeriod" => 2,
            "reuseNeighborSeeds" => false,
            "signatureParamTol" => 1e-2,
            "signatureStateTol" => 0.6,
            "searchMin" => [15.0, 0.2, 15.0, 0.2],
            "searchMax" => [35.0, 4.0, 40.0, 4.0],
            "mapAParam" => "Iref",
            "mapBParam" => "R",
            "mapAMin" => 4.8,
            "mapAMax" => 8.0,
            "mapASteps" => 44,
            "mapBMin" => 7.0,
            "mapBMax" => 14.0,
            "mapBSteps" => 40,
            "mapMaxPeriod" => 8,
            "mapPrecision" => 1e-4,
            "mapIterations" => 700,
            "basinsBifParam" => 5.25,
            "basinsMaxPeriod" => 8,
            "basinsPrecision" => 1e-4,
            "basinsXIndex" => 1,
            "basinsYIndex" => 2,
            "basinsIcTemplate" => [22.0, 1.9, 26.0, 1.4],
            "gridXMin" => 15.0,
            "gridXMax" => 35.0,
            "gridXSteps" => 36,
            "gridYMin" => 0.0,
            "gridYMax" => 4.0,
            "gridYSteps" => 36,
            "lyapunovSteps" => 120,
            "lyapunovIterations" => 220,
            "lyapunovTransient" => 160
        )
    end
    Dict(
        "analysisParams" => Dict("Iref" => 3.0, "Vin" => 15.0, "R" => 10.0),
        "bifurcationParam" => "Iref",
        "paramMin" => 2.6,
        "paramMax" => 4.2,
        "periods" => [1, 2],
        "skeletonParams" => [2.9, 3.2],
        "skeletonParam" => 2.9,
        "initialPoint" => [14.9635, 1.4938, 30.3615, 1.4962],
        "mapInitialPoint" => [14.9635, 1.4938, 30.3615, 1.4962],
        "bfSteps" => 100,
        "bfIterations" => 1200,
        "bfTransient" => 900,
        "nInitial" => 8,
        "solver" => "auto",
        "ds" => 0.01,
        "dsmax" => 0.04,
        "dsmin" => 1e-6,
        "maxSteps" => 500,
        "newtonTol" => 1e-9,
        "newtonMaxIter" => 40,
        "tol" => 1e-8,
        "maxIter" => 80,
        "fdStep" => 1e-7,
        "maxBranchesPerPeriod" => 2,
        "reuseNeighborSeeds" => false,
        "signatureParamTol" => 1e-2,
        "signatureStateTol" => 0.6,
        "searchMin" => [0.0, -2.0, -90.0, 0.0],
        "searchMax" => [35.0, 5.0, 120.0, 6.0],
        "mapAParam" => "Iref",
        "mapBParam" => "R",
        "mapAMin" => 2.4,
        "mapAMax" => 5.0,
        "mapASteps" => 44,
        "mapBMin" => 6.0,
        "mapBMax" => 14.0,
        "mapBSteps" => 40,
        "mapMaxPeriod" => 8,
        "mapPrecision" => 1e-4,
        "mapIterations" => 900,
        "basinsBifParam" => 3.0,
        "basinsMaxPeriod" => 8,
        "basinsPrecision" => 1e-4,
        "basinsXIndex" => 1,
        "basinsYIndex" => 2,
        "basinsIcTemplate" => [14.9635, 1.4938, 30.3615, 1.4962],
        "gridXMin" => 5.0,
        "gridXMax" => 30.0,
        "gridXSteps" => 36,
        "gridYMin" => -1.0,
        "gridYMax" => 4.0,
        "gridYSteps" => 36,
        "lyapunovSteps" => 120,
        "lyapunovIterations" => 260,
        "lyapunovTransient" => 200
    )
end

"""
Return curated presets for a fourth-order converter catalog entry.

`id` is the system key prefix (`cuk_converter` or `sepic_converter`); the
returned presets have stable unique IDs and include atlas, continuation,
brute-force, skeleton, and two-parameter map workflows.
"""
function _fourth_order_converter_presets(id::AbstractString; sepic::Bool=false)
    cfg = _fourth_order_converter_default_run_config(; sepic=sepic)
    label = sepic ? "SEPIC" : "Cuk"
    source_note = sepic ?
        "Debbat et al. (2002) report the first flip at Iref ≈ 5.25 A, reproduced by the exact map." :
        "Debbat et al. (2012) report the first flip at about 4.0 A for Vin = 15 V. Their printed equations, used here exactly, give Iref ≈ 3.0 A at 15 V and about 4.0 A at 20 V."
    atlas_cfg = _atlas_run_config(cfg; overrides=Dict(
        "bfSteps" => sepic ? 40 : 36,
        "bfIterations" => sepic ? 700 : 900,
        "bfTransient" => sepic ? 500 : 700,
        "periods" => [1, 2],
        "atlasReconSteps" => 18,
        "atlasReconPrecision" => 1e-3,
        "atlasSeedPointsPerWindow" => 3,
        "atlasCoverageThreshold" => 0.1,
        "atlasBranchSwitching" => false,
        "maxBranchesPerPeriod" => 1
    ))
    [
        Dict(
            "id" => "$(id)-atlas-flip",
            "label" => "Branch atlas: first flip window",
            "description" => "$label atlas over the current-mode first-flip window. $source_note",
            "analysisType" => "atlas",
            "runConfig" => atlas_cfg
        ),
        Dict(
            "id" => "$(id)-continuation-period1",
            "label" => "Continuation: period-1 branch in Iref",
            "description" => "$label pseudo-arclength continuation of the period-1 switched orbit through the first flip window. $source_note",
            "analysisType" => "continuation",
            "runConfig" => merge(copy(cfg), Dict("periods" => [1], "maxBranchesPerPeriod" => 1))
        ),
        Dict(
            "id" => "$(id)-bf-iref",
            "label" => "Bifurcation diagram: Iref sweep",
            "description" => "$label direct iterate-and-settle diagram over Iref. Use it as a map-supported operating view; continuation is the cleaner view of the period-1 multiplier crossing.",
            "analysisType" => "brute_force",
            "runConfig" => cfg
        ),
        Dict(
            "id" => "$(id)-skeleton-period1",
            "label" => "Skeleton: period-1 orbit",
            "description" => "$label Newton skeleton search at the stable side of the first-flip window.",
            "analysisType" => "skeleton",
            "runConfig" => merge(copy(cfg), Dict("periods" => [1], "nInitial" => 8))
        ),
        Dict(
            "id" => "$(id)-map-iref-r",
            "label" => "Bifurcation map: (Iref, R)",
            "description" => "$label operating map sweeping the current reference against load resistance.",
            "analysisType" => "bifurcation_map",
            "runConfig" => cfg
        )
    ]
end

function _workbench_builtin_system_specs()
    threaded_default = Threads.nthreads() > 1
    specs = [
        Dict(
            "id" => "henon",
            "label" => "Hénon map",
            "kind" => "discrete",
            "description" => "Classic two-dimensional dissipative quadratic map.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region"],
            "constructorOptions" => Dict{String, Any}[],
            "parameterDocs" => Dict(
                "a" => "Primary nonlinearity parameter; increasing it drives the period-doubling cascade.",
                "b" => "Dissipation parameter; controls contraction in the second coordinate. Swept against a in the two-parameter periodicity map."
            ),
            "analysisPresets" => _henon_presets(),
            "analysisDefaults" => Dict(
                "analysisParams" => Dict("a" => 1.0, "b" => 0.3),
                "bifurcationParam" => "a",
                "paramMin" => 0.0,
                "paramMax" => 1.4,
                "periods" => [1, 2, 3, 4],
                "skeletonParams" => [0.6, 1.0, 1.2],
                "bfSteps" => 160,
                "bfIterations" => 260,
                "bfTransient" => 200,
                "nInitial" => 10,
                "solver" => "auto",
                "ds" => 0.01,
                "dsmax" => 0.05,
                "dsmin" => 1e-6,
                "maxSteps" => 800,
                "newtonTol" => 1e-10,
                "newtonMaxIter" => 30,
                "tol" => 1e-10,
                "maxIter" => 50,
                "fdStep" => 1e-6,
                "maxBranchesPerPeriod" => 4,
                "threaded" => threaded_default,
                "reuseNeighborSeeds" => false,
                "signatureParamTol" => 1e-2,
                "signatureStateTol" => 0.4,
                "searchMin" => [-2.0, -1.0],
                "searchMax" => [2.0, 1.0],
                "skeletonParam" => 1.2,
                "basinsBifParam" => 1.0,
                "basinsMaxPeriod" => 8,
                "basinsPrecision" => 1e-4,
                "gridXMin" => -2.0,
                "gridXMax" => 2.0,
                "gridXSteps" => 40,
                "gridYMin" => -1.0,
                "gridYMax" => 1.0,
                "gridYSteps" => 40,
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.0,
                "mapAMax" => 1.4,
                "mapASteps" => 60,
                "mapBMin" => 0.0,
                "mapBMax" => 0.35,
                "mapBSteps" => 60,
                "mapMaxPeriod" => 8,
                "mapPrecision" => 1e-3,
                "mapIterations" => 240
            )
        ),
        Dict(
            "id" => "buck",
            "label" => "Buck converter",
            "kind" => "discrete",
            "description" => "Piecewise-smooth switching map for a DC-DC buck converter.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region"],
            "constructorOptions" => Dict{String, Any}[],
            "parameterDocs" => Dict(
                "Iref" => "Reference current threshold that drives the switching event.",
                "Ein" => "Input voltage parameter for the converter."
            ),
            "analysisPresets" => _buck_presets(),
            "analysisDefaults" => Dict(
                "analysisParams" => Dict("Iref" => 0.8, "Ein" => 10.0),
                "bifurcationParam" => "Iref",
                "paramMin" => 0.2,
                "paramMax" => 1.2,
                "periods" => [1, 2, 3],
                "skeletonParams" => [0.6, 0.8, 1.0],
                "bfSteps" => 120,
                "bfIterations" => 240,
                "bfTransient" => 180,
                "nInitial" => 8,
                "solver" => "auto",
                "ds" => 0.005,
                "dsmax" => 0.02,
                "dsmin" => 1e-6,
                "maxSteps" => 700,
                "newtonTol" => 1e-10,
                "newtonMaxIter" => 35,
                "tol" => 1e-9,
                "maxIter" => 60,
                "fdStep" => 1e-6,
                "maxBranchesPerPeriod" => 3,
                "threaded" => threaded_default,
                "reuseNeighborSeeds" => false,
                "signatureParamTol" => 5e-3,
                "signatureStateTol" => 0.2,
                "searchMin" => [0.0, 0.0],
                "searchMax" => [20.0, 5.0],
                "skeletonParam" => 0.8,
                "basinsBifParam" => 0.8,
                "basinsMaxPeriod" => 6,
                "basinsPrecision" => 1e-4,
                "gridXMin" => 0.0,
                "gridXMax" => 20.0,
                "gridXSteps" => 30,
                "gridYMin" => 0.0,
                "gridYMax" => 3.0,
                "gridYSteps" => 30,
                "mapAParam" => "Iref",
                "mapBParam" => "Ein",
                "mapAMin" => 0.3,
                "mapAMax" => 1.2,
                "mapASteps" => 30,
                "mapBMin" => 8.0,
                "mapBMax" => 16.0,
                "mapBSteps" => 24,
                "mapMaxPeriod" => 8,
                "mapPrecision" => 1e-4,
                "mapIterations" => 260
            )
        ),
        Dict(
            "id" => "buck_voltage_mode",
            "label" => "Buck converter (voltage-mode)",
            "kind" => "discrete",
            "description" => "Regular-sampled voltage-mode PWM buck converter; closed-form 2D map (Deane–Hamill 1990 circuit, Yuan–Banerjee–Ott–Yorke 1998). The default presets sweep loop gain and show a Neimark–Sacker bifurcation (torus birth) near gain ≈ 1.46; the duty-clamp can also produce border-collision events at parameters where the duty saturates.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region"],
            "constructorOptions" => [
                Dict("name" => "L", "label" => "L", "type" => "float", "default" => 20e-3, "min" => 1e-3, "max" => 100e-3, "step" => 1e-3, "description" => "Output filter inductance. Default 20 mH (Deane–Hamill)."),
                Dict("name" => "C", "label" => "C", "type" => "float", "default" => 47e-6, "min" => 1e-6, "max" => 500e-6, "step" => 1e-6, "description" => "Output filter capacitance. Default 47 µF (Deane–Hamill)."),
                Dict("name" => "T", "label" => "T", "type" => "float", "default" => 400e-6, "min" => 50e-6, "max" => 2e-3, "step" => 10e-6, "description" => "Switching period. Default 400 µs (2.5 kHz clock)."),
                Dict("name" => "VL", "label" => "VL", "type" => "float", "default" => 3.8, "min" => 0.0, "max" => 10.0, "step" => 0.1, "description" => "Lower bound of the PWM sawtooth ramp."),
                Dict("name" => "VU", "label" => "VU", "type" => "float", "default" => 8.2, "min" => 1.0, "max" => 15.0, "step" => 0.1, "description" => "Upper bound of the PWM sawtooth ramp.")
            ],
            "parameterDocs" => Dict(
                "E" => "Input (supply) voltage. Held fixed (24 V) in the default gain sweep; it sets the operating point and the input level for the (gain, E) 2D map.",
                "Vref" => "Reference voltage the controller regulates the output toward.",
                "R" => "Load resistance across the output capacitor.",
                "gain" => "Proportional loop gain of the voltage-mode controller and the primary bifurcation parameter. The regulated period-1 orbit is stable for gain ≲ 1.46 (complex-conjugate multiplier pair) and loses stability in a Neimark–Sacker bifurcation there, giving a quasiperiodic torus with mode-locked windows and chaos beyond."
            ),
            "analysisPresets" => _buck_vm_presets(),
            "analysisDefaults" => merge(
                _buck_vm_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "basinsBifParam" => 1.45,
                    "basinsMaxPeriod" => 8,
                    "basinsPrecision" => 1e-4,
                    "gridXMin" => 4.0,
                    "gridXMax" => 14.0,
                    "gridXSteps" => 60,
                    "gridYMin" => 0.05,
                    "gridYMax" => 0.55,
                    "gridYSteps" => 60,
                    "mapAParam" => "gain",
                    "mapBParam" => "E",
                    "mapAMin" => 1.0,
                    "mapAMax" => 2.4,
                    "mapASteps" => 56,
                    "mapBMin" => 12.0,
                    "mapBMax" => 36.0,
                    "mapBSteps" => 56,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-4,
                    "mapIterations" => 4000
                )
            )
        ),
        Dict(
            "id" => "boost_converter",
            "label" => "Boost converter (peak-current)",
            "kind" => "discrete",
            "description" => "Peak-current-mode PWM boost converter; closed-form 2D map (decoupled ON ramp + coupled LC OFF stage). Sweeping the peak-current reference Iref shows the classic current-mode subharmonic period-doubling cascade to chaos (period-2 near Iref ≈ 1.75, chaos beyond Iref ≈ 2.7) with a period-3 window near Iref ≈ 4.8. The cascade is monostable, so basins is not offered; slope compensation (Sc) stabilises it.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "L", "label" => "L", "type" => "float", "default" => 1e-3, "min" => 1e-4, "max" => 10e-3, "step" => 1e-4, "description" => "Inductance. Default 1 mH."),
                Dict("name" => "C", "label" => "C", "type" => "float", "default" => 12e-6, "min" => 1e-6, "max" => 200e-6, "step" => 1e-6, "description" => "Output filter capacitance. Default 12 µF."),
                Dict("name" => "T", "label" => "T", "type" => "float", "default" => 100e-6, "min" => 10e-6, "max" => 1e-3, "step" => 5e-6, "description" => "Switching period. Default 100 µs (10 kHz clock).")
            ],
            "parameterDocs" => Dict(
                "Iref" => "Peak-current reference and primary bifurcation parameter. The switch turns off when the inductor current reaches Iref. The period-1 orbit is stable for Iref ≲ 1.75 A (duty ratio below 1/2); above it the current-mode subharmonic instability drives a period-doubling cascade to chaos.",
                "E" => "Input (supply) voltage. Held fixed (10 V) in the default Iref sweep; sets the inductor charging slope E/L and the operating point.",
                "R" => "Load resistance across the output capacitor; sets the output voltage level and the OFF-stage damping.",
                "Sc" => "Slope-compensation rate (A/s) subtracted from the reference during the ON stage. Sc = 0 is uncompensated (cascade present); raising Sc widens the stable period-1 region and is the standard cure for the subharmonic instability."
            ),
            "analysisPresets" => _boost_presets(),
            "analysisDefaults" => merge(
                _boost_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "Iref",
                    "mapBParam" => "Sc",
                    "mapAMin" => 0.5,
                    "mapAMax" => 4.5,
                    "mapASteps" => 56,
                    "mapBMin" => 0.0,
                    "mapBMax" => 4000.0,
                    "mapBSteps" => 56,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-4,
                    "mapIterations" => 2000
                )
            )
        ),
        Dict(
            "id" => "cuk_converter",
            "label" => "Cuk converter (peak-current)",
            "kind" => "discrete",
            "description" => "Generated four-state current-programmed Cuk converter map with state order [vC2, iL2, vC1, iL1]. The switch starts ON at the clock edge and opens when iL1+iL2 reaches Iref. Defaults follow Debbat, El Aroudi, and Bouyadjra (2012); the exact map from the printed matrices places the first flip near Iref ≈ 3.0 A.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "bifurcation_map"],
            "constructorOptions" => _fourth_order_converter_constructor_options(:cuk),
            "parameterDocs" => _fourth_order_converter_docs(),
            "analysisPresets" => _fourth_order_converter_presets("cuk_converter"),
            "analysisDefaults" => merge(
                _fourth_order_converter_default_run_config(),
                Dict("threaded" => threaded_default)
            )
        ),
        Dict(
            "id" => "sepic_converter",
            "label" => "SEPIC converter (peak-current)",
            "kind" => "discrete",
            "description" => "Generated four-state current-programmed SEPIC converter map with state order [vC2, iL2, vC1, iL1]. The switch starts ON at the clock edge and opens when iL1+iL2 reaches Iref. Defaults follow Debbat, El Aroudi, Giral, and Martinez-Salamero (2002), including the first flip near Iref ≈ 5.25 A.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "bifurcation_map"],
            "constructorOptions" => _fourth_order_converter_constructor_options(:sepic),
            "parameterDocs" => _fourth_order_converter_docs(; sepic=true),
            "analysisPresets" => _fourth_order_converter_presets("sepic_converter"; sepic=true),
            "analysisDefaults" => merge(
                _fourth_order_converter_default_run_config(; sepic=true),
                Dict("threaded" => threaded_default)
            )
        ),
        Dict(
            "id" => "vilnius",
            "label" => "Vilnius oscillator",
            "kind" => "continuous",
            "description" => "Three-parameter Vilnius oscillator (Ipatovs et al. 2023).",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "basins", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "b", "label" => "b", "type" => "float", "default" => 30.0, "min" => 5.0, "max" => 80.0, "step" => 0.5, "description" => "Slow subsystem forcing / bias parameter in the Vilnius oscillator."),
                Dict("name" => "ε", "label" => "ε", "type" => "float", "default" => 0.2, "min" => 0.01, "max" => 0.5, "step" => 0.01, "description" => "Timescale-separation parameter in ε·dz/dt = ... ; smaller values stiffen the dynamics.")
            ],
            "parameterDocs" => Dict(
                "a" => "Linear feedback / damping parameter, swept in the bifurcation diagrams of Ipatovs et al. (2023).",
                "b" => "Bias term driving the z-subsystem.",
                "ε" => "Small parameter controlling the stiffness / timescale separation of the z dynamics."
            ),
            "analysisPresets" => _vilnius_presets(),
            "analysisDefaults" => Dict(
                "bifurcationParam" => "a",
                "analysisParams" => Dict("a" => 0.2, "b" => 30.0, "ε" => 0.2),
                "paramMin" => 0.05,
                "paramMax" => 0.6,
                "periods" => [1, 2, 3, 4],
                "skeletonParams" => [0.10, 0.22, 0.38, 0.48],
                "highPeriodSplitAt" => 2,
                "highPeriodSkeletons" => [0.48],
                "bfSteps" => 180,
                "bfIterations" => 360,
                "bfTransient" => 300,
                "nInitial" => 6,
                "solver" => "auto",
                "ds" => 0.002,
                "dsmax" => 0.008,
                "dsmin" => 1e-7,
                "maxSteps" => 900,
                "newtonTol" => 1e-8,
                "newtonMaxIter" => 30,
                "tol" => 1e-6,
                "maxIter" => 30,
                "fdStep" => 1e-6,
                "maxBranchesPerPeriod" => 4,
                "threaded" => threaded_default,
                "reuseNeighborSeeds" => true,
                "signatureParamTol" => 1e-2,
                "signatureStateTol" => 0.75,
                "searchMin" => [-70.0, 15.0],
                "searchMax" => [-20.0, 30.0],
                "skeletonParam" => 0.48,
                "phaseTimeStart" => 0.0,
                "phaseTimeStop" => 600.0,
                "phaseTailFraction" => 0.5,
                "phasePoincareCrossings" => 30,
                "phaseMaxSavedPoints" => 0,
                "basinsBifParam" => 0.3375,
                "basinsXIndex" => 1,
                "basinsYIndex" => 3,
                "basinsIcTemplate" => [0.0, 0.1, 0.0],
                "basinsMaxPeriod" => 4,
                "basinsPrecision" => 1e-3,
                "gridXMin" => -0.5,
                "gridXMax" => 0.5,
                "gridXSteps" => 20,
                "gridYMin" => 18.0,
                "gridYMax" => 27.0,
                "gridYSteps" => 20,
                "mapAParam" => "a",
                "mapBParam" => "b",
                "mapAMin" => 0.05,
                "mapAMax" => 0.6,
                "mapASteps" => 50,
                "mapBMin" => 20.0,
                "mapBMax" => 40.0,
                "mapBSteps" => 40,
                "mapMaxPeriod" => 8,
                "mapPrecision" => 1e-3,
                "mapIterations" => 200
            )
        ),
        Dict(
            "id" => "colpitts_simple",
            "label" => "Colpitts oscillator (simple)",
            "kind" => "continuous",
            "description" => "Piecewise-linear Colpitts oscillator following the circuit equations of Behzad and Hamdipour (2021), with the Poincaré section at I_L = 0.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => _colpitts_constructor_options(simple=true),
            "parameterDocs" => _colpitts_parameter_docs(),
            "analysisPresets" => vcat(_colpitts_presets("colpitts_simple"), [_colpitts_simple_atlas_preset()]),
            "analysisDefaults" => merge(
                _colpitts_simple_beta_continuation_run_config(),
                Dict(
                "threaded" => threaded_default,
                "mapAParam" => "C1",
                "mapBParam" => "C2",
                "mapAMin" => 30e-9,
                "mapAMax" => 60e-9,
                "mapASteps" => 100,
                "mapBMin" => 30e-9,
                "mapBMax" => 60e-9,
                "mapBSteps" => 100,
                "mapMaxPeriod" => 10,
                "mapPrecision" => 1e-3,
                "mapIterations" => 180
            ))
        ),
        Dict(
            "id" => "colpitts_exponential",
            "label" => "Colpitts oscillator (exponential)",
            "kind" => "continuous",
            "description" => "Colpitts oscillator following the circuit equations of Behzad and Hamdipour (2021), with the piecewise-linear base current replaced by an exponential collector-current law and the Poincaré section at I_L = 0.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => _colpitts_constructor_options(),
            "parameterDocs" => _colpitts_parameter_docs(),
            "analysisPresets" => vcat(_colpitts_presets("colpitts_exponential"), [_colpitts_exponential_atlas_preset()]),
            "analysisDefaults" => merge(
                _colpitts_voltage_cascade_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "C1",
                    "mapBParam" => "C2",
                    "mapAMin" => 30e-9,
                    "mapAMax" => 60e-9,
                    "mapASteps" => 100,
                    "mapBMin" => 30e-9,
                    "mapBMax" => 60e-9,
                    "mapBSteps" => 100,
                    "mapMaxPeriod" => 10,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 180
                )
            )
        ),
        Dict(
            "id" => "colpitts_dynamic_beta",
            "label" => "Colpitts oscillator (dynamic β)",
            "kind" => "continuous",
            "description" => "Exponential Colpitts model with current-dependent β fitted to the 2N3904 datasheet gain curve.",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => _colpitts_constructor_options(dynamic_beta=true),
            "parameterDocs" => _colpitts_parameter_docs(dynamic_beta=true),
            "analysisPresets" => vcat(_colpitts_presets("colpitts_dynamic_beta"; dynamic_beta=true), [_colpitts_dynamic_beta_atlas_preset()]),
            "analysisDefaults" => merge(
                _colpitts_voltage_cascade_run_config(dynamic_beta=true),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "C1",
                    "mapBParam" => "C2",
                    "mapAMin" => 30e-9,
                    "mapAMax" => 60e-9,
                    "mapASteps" => 100,
                    "mapBMin" => 30e-9,
                    "mapBMax" => 60e-9,
                    "mapBSteps" => 100,
                    "mapMaxPeriod" => 10,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 180
                )
            )
        ),
        Dict(
            "id" => "ikeda",
            "label" => "Ikeda map",
            "kind" => "discrete",
            "description" => "Two-dimensional discrete map for the field amplitude in an optical ring cavity (Hammel–Jones–Moloney 1985).",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region"],
            "constructorOptions" => [
                Dict("name" => "a", "label" => "a", "type" => "float", "default" => 0.4, "min" => 0.0, "max" => 1.5, "step" => 0.01, "description" => "Phase-law offset constant; overridden by the swept `a` value when it is bifurcated. Default 0.4 matches the canonical 1985 form."),
                Dict("name" => "b", "label" => "b", "type" => "float", "default" => 6.0, "min" => 1.0, "max" => 12.0, "step" => 0.1, "description" => "Phase-law denominator strength controlling the nonlinearity. Default 6.0 matches the canonical 1985 form.")
            ],
            "parameterDocs" => Dict(
                "u" => "Loss / feedback magnitude. Primary bifurcation parameter: u ≈ 0.5 is the stable fixed point, the period-doubling cascade opens around u ≈ 0.7, and u ≈ 0.85–0.9 is the chaotic regime.",
                "a" => "Constant phase offset in t_n = a − b/(1 + x² + y²). Held at 0.4 in the standard parameterization.",
                "b" => "Phase-denominator coefficient in t_n = a − b/(1 + x² + y²). Held at 6.0 in the standard parameterization."
            ),
            "analysisPresets" => _ikeda_presets(),
            "analysisDefaults" => merge(
                _ikeda_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "basinsBifParam" => 0.85,
                    "basinsMaxPeriod" => 8,
                    "basinsPrecision" => 1e-4,
                    "gridXMin" => -1.0,
                    "gridXMax" => 2.0,
                    "gridXSteps" => 60,
                    "gridYMin" => -2.5,
                    "gridYMax" => 1.0,
                    "gridYSteps" => 60,
                    "mapAParam" => "u",
                    "mapBParam" => "b",
                    "mapAMin" => 0.4,
                    "mapAMax" => 0.95,
                    "mapASteps" => 60,
                    "mapBMin" => 4.0,
                    "mapBMax" => 8.0,
                    "mapBSteps" => 60,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 220
                )
            )
        ),
        Dict(
            "id" => "rossler",
            "label" => "Rössler oscillator",
            "kind" => "continuous",
            "description" => "Canonical three-dimensional chaotic ODE with a single quadratic nonlinearity (Rössler 1976).",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "bifurcation_map"],
            "constructorOptions" => [
                Dict("name" => "a", "label" => "a", "type" => "float", "default" => 0.2, "min" => 0.0, "max" => 0.5, "step" => 0.005, "description" => "Linear feedback coefficient in dy/dt = x + a·y. Standard value 0.2."),
                Dict("name" => "b", "label" => "b", "type" => "float", "default" => 0.2, "min" => 0.0, "max" => 2.0, "step" => 0.01, "description" => "Constant injection in dz/dt = b + z(x − c). Standard value 0.2."),
                Dict("name" => "c", "label" => "c", "type" => "float", "default" => 5.7, "min" => 1.5, "max" => 12.0, "step" => 0.05, "description" => "Sweep parameter in dz/dt = b + z(x − c). Canonical chaotic value 5.7 (Rössler 1976).")
            ],
            "parameterDocs" => Dict(
                "a" => "Linear feedback coefficient. Period-doubling onset and chaos shift with a; held at 0.2 in textbook sweeps.",
                "b" => "Constant injection into the z subsystem. Held at 0.2 in textbook sweeps.",
                "c" => "Primary bifurcation parameter for the standard cascade: c ≈ 2.5 period-1, 3.5 period-2, 4.0 period-4, 4.23 chaos onset, 4.6 period-3 window, 5.7 fully developed chaos."
            ),
            "analysisPresets" => _rossler_presets(),
            "analysisDefaults" => merge(
                _rossler_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "mapAParam" => "c",
                    "mapBParam" => "a",
                    "mapAMin" => 2.0,
                    "mapAMax" => 6.0,
                    "mapASteps" => 60,
                    "mapBMin" => 0.05,
                    "mapBMax" => 0.4,
                    "mapBSteps" => 60,
                    "mapMaxPeriod" => 8,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 200
                )
            )
        ),
        Dict(
            "id" => "memristive_diode_bridge",
            "label" => "Memristive diode bridge (BPF)",
            "kind" => "continuous",
            "description" => "Third-order memristive diode-bridge band-pass-filter chaotic circuit (Xu et al. 2017). Sweeping a = R²C/L from 0.001 to 0.1 gives period, period-doubling, chaos, and a period-3 window near a ≈ 0.031, with coexisting (multistable) attractors under different initial conditions — the basins preset maps them. Stiff near the origin (uses the auto solver).",
            "supportedAnalyses" => ["continuation", "atlas", "brute_force", "phase_portrait", "skeleton", "basins", "bifurcation_map", "robust_chaos", "robust_chaos_region"],
            "constructorOptions" => [
                Dict("name" => "c", "label" => "c", "type" => "float", "default" => 6.02e-6, "min" => 1e-7, "max" => 1e-4, "step" => 1e-7, "description" => "Diode-bridge scale c = 2ρRI_S. Tiny (≈6e-6) and held fixed; barely affects the in-plane dynamics."),
                Dict("name" => "k", "label" => "k", "type" => "float", "default" => 0.05, "min" => 0.0, "max" => 0.2, "step" => 0.005, "description" => "BPF feedback ratio k = R_i/R_f. Standard value 0.05.")
            ],
            "parameterDocs" => Dict(
                "a" => "Primary bifurcation parameter a = R²C/L (varied via the capacitors in hardware). a ≈ 0.014 period-1, 0.022 period-2, 0.028 chaos (spiral), 0.031 period-3 window; chaos fills 0.025 < a < 0.056.",
                "c" => "Diode-bridge scale c = 2ρRI_S ≈ 6.02e-6. Held fixed; the eigenvalues at the origin are essentially independent of it.",
                "k" => "Band-pass-filter feedback ratio k = R_i/R_f (≈ 0.05). Secondary parameter for the 2D (a, k) map."
            ),
            "analysisPresets" => _mdb_presets(),
            "analysisDefaults" => merge(
                _mdb_default_run_config(),
                Dict(
                    "threaded" => threaded_default,
                    "basinsBifParam" => 0.0155,
                    "basinsMaxPeriod" => 6,
                    "basinsPrecision" => 1e-3,
                    "gridXMin" => -1.5,
                    "gridXMax" => 1.5,
                    "gridXSteps" => 50,
                    "gridYMin" => -1.5,
                    "gridYMax" => 1.5,
                    "gridYSteps" => 50,
                    "mapAParam" => "a",
                    "mapBParam" => "k",
                    "mapAMin" => 0.001,
                    "mapAMax" => 0.08,
                    "mapASteps" => 44,
                    "mapBMin" => 0.02,
                    "mapBMax" => 0.08,
                    "mapBSteps" => 32,
                    "mapMaxPeriod" => 6,
                    "mapPrecision" => 1e-3,
                    "mapIterations" => 90
                )
            )
        )
    ]
    return _apply_workbench_extended_analysis_support!(specs)
end

function _workbench_imported_specs()
    lock(_WORKBENCH_LOCK) do
        return collect(values(_WORKBENCH_IMPORTED_SPECS))
    end
end

"""Built-in and imported systems available in the workbench."""
function _workbench_system_specs()
    vcat(_workbench_builtin_system_specs(), _workbench_imported_specs())
end

_workbench_system_spec(key::AbstractString) = begin
    for spec in _workbench_system_specs()
        spec["id"] == key && return spec
    end
    error("Unknown workbench system '$key'.")
end


_json_safe(value::Nothing) = nothing
_json_safe(value::AbstractDict) = Dict{String, Any}(String(k) => _json_safe(v) for (k, v) in pairs(value))
_json_safe(value::NamedTuple) = Dict{String, Any}(String(k) => _json_safe(v) for (k, v) in pairs(value))
_json_safe(value::AbstractMatrix) = [_json_safe(collect(row)) for row in eachrow(value)]
_json_safe(value::AbstractVector) = [_json_safe(v) for v in value]
_json_safe(value::Tuple) = [_json_safe(v) for v in value]
_json_safe(value::Real) = isfinite(value) ? value : nothing
_json_safe(value) = _plain(value)
