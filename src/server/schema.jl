"""Supported analysis presets shown in the UI. Atlas is first so the UI
defaults to it on initial load."""
function _workbench_analysis_specs()
    [
        Dict(
            "id" => "atlas",
            "label" => "Automatic continuation atlas",
            "description" => "Uses a brute-force reconnaissance sweep to discover likely periodic windows, recover local periodic seeds, continue distinct branches, and adaptively refine unresolved gaps. Default analysis.",
            "supportsRefinement" => true,
            "capabilities" => Dict(
                "plotKind" => "overlay",
                "producesBranches" => true,
                "supportsRefinement" => true,
                "supportsSlice" => false,
                "viewToggles" => ["atlasWindows", "atlasGaps", "atlasSeedPoints"]
            )
        ),
        Dict(
            "id" => "continuation",
            "label" => "Continuation branches",
            "description" => "Runs continuation from periodic skeleton seeds without recomputing a fresh brute-force diagram.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "overlay",
                "producesBranches" => true,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "brute_force",
            "label" => "Brute-force diagram",
            "description" => "Sweeps one bifurcation parameter and records the observed attractor points.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "lyapunov_diagram",
            "label" => "Lyapunov diagram",
            "description" => "Sweeps one bifurcation parameter and estimates the largest Lyapunov exponent at each sample.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "lyapunov_field",
            "label" => "Lyapunov field",
            "description" => "Sweeps two parameters directly and estimates the largest Lyapunov exponent at each grid cell without first running period classification.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "codim2_curves",
            "label" => "Codim-2 curves",
            "description" => "Overlays traced codimension-2 bifurcation curves on a 2D parameter heatmap base.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "phase_portrait",
            "label" => "Phase portrait",
            "description" => "Integrates a fixed-parameter continuous system and plots the trajectory tail with Poincaré section crossings.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "phase_portrait",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "power_spectrum",
            "label" => "Power spectrum",
            "description" => "Integrates a continuous system at one or more parameter values and plots the retained time tail beside its one-sided FFT power spectrum.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "spectrum",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "skeleton",
            "label" => "Periodic skeleton",
            "description" => "Finds periodic orbits at a fixed parameter value using Newton iteration from a seed grid.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "scatter",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "basins",
            "label" => "Basins of attraction",
            "description" => "Builds an initial-condition grid and colors each point by the detected periodicity of the resulting attractor.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => false,
                "viewToggles" => String[]
            )
        ),
        Dict(
            "id" => "bifurcation_map",
            "label" => "2D bifurcation map",
            "description" => "Sweeps two parameters simultaneously and records the detected periodicity across the parameter plane.",
            "supportsRefinement" => false,
            "capabilities" => Dict(
                "plotKind" => "heatmap",
                "producesBranches" => false,
                "supportsRefinement" => false,
                "supportsSlice" => true,
                "viewToggles" => String[]
            )
        )
    ]
end

function _workbench_analysis_option_docs()
    Dict{String, String}(
        "bifurcationParam" => "Model parameter swept along the horizontal axis for 1D analyses and used as the continuation parameter in overlay runs.",
        "linkedBifurcationParams" => "Additional parameters that should be swept together with the primary bifurcation parameter over the same value range. Use this for linked sweeps such as V1=V2 or C1=C2. Hold Command/Ctrl to select multiple linked sweep parameters.",
        "paramMin" => "Lower bound of the selected bifurcation-parameter interval.",
        "paramMax" => "Upper bound of the selected bifurcation-parameter interval.",
        "periods" => "Comma-separated list of orbit periods to seed and continue. Overlay and skeleton runs attempt each listed period.",
        "skeletonParams" => "Comma-separated parameter values where periodic skeleton seeds are searched before continuation starts.",
        "highPeriodSplitAt" => "Periods above this threshold can be processed in a separate batch with stricter limits to keep high-period searches manageable.",
        "highPeriodSkeletons" => "Optional skeleton-parameter values used only for periods above the split threshold.",
        "skeletonParam" => "Single parameter value used for the standalone skeleton analysis.",
        "bfSteps" => "Number of parameter samples used in the one-dimensional brute-force sweep.",
        "bfIterations" => "Number of post-transient iterations or section crossings recorded per parameter sample.",
        "bfTransient" => "Initial iterations or crossings discarded before measurements are recorded.",
        "bruteForceGridCache" => "Reuse exact previously computed one-dimensional brute-force parameter-sample blocks when every classification-affecting setting matches. No interpolation or orbit resampling is used.",
        "codim2Periods" => "Comma-separated orbit periods whose codimension-2 curves should be traced and overlaid on the current 2D parameter-plane heatmap.",
        "codim2Kind" => "Select which bifurcation family to trace across the secondary-parameter sweep.",
        "codim2TrackingMode" => "Choose how multiple slice-local codim-2 candidates are promoted to the returned curve: track the nearest continuous family, or select the minimum/maximum candidate independently on each slice.",
        "codim2EndpointMargin" => "Ignore slice candidates that lie too close to the primary continuation endpoints, which often removes edge artefacts from the stitched curve.",
        "spectrumParamValues" => "Optional comma-separated values of the selected bifurcation parameter. Leave blank to analyze only the current fixed parameter point from Analysis parameters.",
        "spectrumTimeStart" => "Integration start time for the uniformly sampled power-spectrum solve.",
        "spectrumTimeStop" => "Integration stop time for the uniformly sampled power-spectrum solve.",
        "spectrumDt" => "Uniform sample interval used before the FFT is computed.",
        "spectrumTailFraction" => "Fraction of the saved signal retained from the tail before detrending, windowing, and FFT estimation.",
        "spectrumStateIndex" => "State coordinate whose retained time tail and power spectrum are plotted.",
        "spectrumWindow" => "Spectral window applied before the FFT. Hann reduces leakage; None keeps the raw detrended tail.",
        "solver" => "ODE integrator used for continuous systems. Auto switches to a stiff-aware choice when the ε parameter is small.",
        "nInitial" => "Number of initial guesses used when searching for periodic-orbit seeds with Newton iteration.",
        "maxBranchesPerPeriod" => "Upper limit on how many distinct continuation branches are kept for each requested period.",
        "ds" => "Initial pseudo-arclength continuation step size.",
        "dsmax" => "Largest continuation step size allowed once the branch is progressing smoothly.",
        "dsmin" => "Smallest continuation step size permitted before continuation gives up.",
        "maxSteps" => "Maximum number of continuation predictor-corrector steps per branch.",
        "palcAggressiveness" => "PALC step-adaptation aggressiveness factor (BifurcationKit default 0.5). Higher values let PALC grow the step faster on flat branch regions when accuracy allows.",
        "reseedEnabled" => "When a continuation direction dies in the parameter interior, extrapolate the trailing trajectory and resume from a fresh skeleton seed.",
        "reseedMaxAttempts" => "Maximum re-seed attempts per continuation direction before giving up.",
        "reseedSkeletonInitial" => "Initial conditions handed to the targeted skeleton search for each re-seed attempt.",
        "newtonTol" => "Newton correction tolerance used by continuation.",
        "newtonMaxIter" => "Maximum Newton iterations allowed for each continuation step.",
        "tol" => "Newton tolerance used while locating periodic skeleton seeds.",
        "maxIter" => "Maximum Newton iterations allowed when solving for skeleton seeds.",
        "fdStep" => "Finite-difference step size used when estimating Jacobians for continuous-system skeleton searches.",
        "signatureParamTol" => "Tolerance used when deciding whether two branches overlap in parameter space.",
        "signatureStateTol" => "Tolerance used when deciding whether two branches represent the same state-space solution family.",
        "atlasMaxPeriod" => "Largest period that atlas reconnaissance should consider when the explicit period list is empty or broader coverage is desired.",
        "atlasReconSteps" => "Number of coarse reconnaissance samples taken across the current parameter interval before local recovery begins.",
        "atlasReconPrecision" => "Tolerance used while classifying local orbit closure errors during atlas reconnaissance.",
        "atlasWindowMinSupport" => "Minimum number of reconnaissance hits required before a candidate periodic window is kept for recovery.",
        "atlasWindowMergeGap" => "How many uncertain samples atlas may bridge when merging nearby windows with the same detected period.",
        "atlasSeedPointsPerWindow" => "Maximum number of brute-force-derived seed points retained for each candidate window.",
        "atlasSeedBoxPadding" => "Padding applied around local orbit clouds when constructing search boxes for skeleton recovery.",
        "atlasSkeletonRetryBudget" => "How many representative reconnaissance samples atlas may retry per candidate window when skeleton recovery is difficult.",
        "atlasContinuationRetryBudget" => "How many localized continuation retries atlas may attempt for each recovered seed.",
        "atlasMaxRefinementDepth" => "Maximum recursion depth for unresolved atlas gaps. Higher values increase adaptivity and cost.",
        "atlasCoverageThreshold" => "Minimum fraction of a detected window that must be covered before atlas marks it as recovered.",
        "atlasBranchSwitching" => "Enable limited branch-switching / child-period probe heuristics when the atlas backend supports them.",
        "atlasTimeBudget" => "Optional wall-clock budget in seconds for the atlas backend. Leave empty for no explicit time cap.",
        "threaded" => "When enabled, the workbench asks the Julia backend to use threaded implementations where available. This only speeds things up when the server was launched with more than one Julia thread.",
        "reuseNeighborSeeds" => "For continuous systems, reuse converged seeds from nearby parameter values to accelerate further branch discovery.",
        "trimToMinimalPeriod" => "Trim each period-N continuation branch to the points whose minimal period is exactly N, dropping lower-period alias segments.",
        "basinsBifParam" => "Fixed bifurcation-parameter value used while computing a basins-of-attraction grid.",
        "gridXMin" => "Lower x bound of the initial-condition grid used for basins analyses.",
        "gridXMax" => "Upper x bound of the initial-condition grid used for basins analyses.",
        "gridXSteps" => "Number of x samples in the initial-condition grid.",
        "gridYMin" => "Lower y bound of the initial-condition grid used for basins analyses.",
        "gridYMax" => "Upper y bound of the initial-condition grid used for basins analyses.",
        "gridYSteps" => "Number of y samples in the initial-condition grid.",
        "basinsMaxPeriod" => "Largest period that the basins detector will attempt to classify.",
        "basinsPrecision" => "Orbit-matching tolerance used when detecting the final attractor period in a basins computation.",
        "basinsGridCache" => "Reuse exact previously computed basins grid cells when every classification-affecting setting matches. No interpolation is used.",
        "mapAParam" => "First parameter axis used for the 2D bifurcation map.",
        "mapBParam" => "Second parameter axis used for the 2D bifurcation map.",
        "mapALinkedParams" => "Additional parameters set to the Map A value at every grid point. Use this for grouped axes such as C1=C2 against β. Hold Command/Ctrl to select multiple linked parameters.",
        "mapBLinkedParams" => "Additional parameters set to the Map B value at every grid point. Hold Command/Ctrl to select multiple linked parameters.",
        "mapAMin" => "Lower bound of parameter A in the 2D bifurcation map.",
        "mapAMax" => "Upper bound of parameter A in the 2D bifurcation map.",
        "mapASteps" => "Number of samples taken along parameter A.",
        "mapBMin" => "Lower bound of parameter B in the 2D bifurcation map.",
        "mapBMax" => "Upper bound of parameter B in the 2D bifurcation map.",
        "mapBSteps" => "Number of samples taken along parameter B.",
        "mapMaxPeriod" => "Largest period that the 2D bifurcation-map detector will attempt to classify at each parameter-grid point.",
        "mapAmplitudeCutoff" => "Strictly positive state-amplitude cutoff used when divergent-cell bailout is enabled.",
        "mapDivergenceBailout" => "When enabled, stop classifying a 2D map grid cell as soon as its state exceeds the positive amplitude cutoff.",
        "mapGridCache" => "Reuse exact previously computed 2D parameter-plane grid cells when every classification-affecting setting matches. Lyapunov-field-only runs cache exponent cells directly without interpolating them.",
        "mapAdaptiveRefinement" => "When enabled for fixed-seed 2D maps, detect cells whose corner period, status, or confidence differs and compute extra sparse samples near those boundaries.",
        "mapAdaptiveBudget" => "Maximum number of extra adaptive 2D map samples. Set 0 to use a conservative automatic budget based on the coarse grid size.",
        "mapAdaptiveMaxDepth" => "Maximum recursive subdivision depth for adaptive 2D map boundary refinement.",
        "mapAdaptiveMinConfidence" => "Optional confidence floor for adaptive 2D map refinement. Cells with any corner below this closure confidence are refined; 0 disables this trigger.",
        "mapAdaptiveConfidenceDelta" => "Optional confidence-range trigger for adaptive 2D map refinement. Cells whose corner confidence range exceeds this value are refined; 0 disables this trigger.",
        "mapSeedMode" => "Choose whether each 2D map cell starts from the fixed initial condition, follows neighbouring cells with the full transient budget, or uses accelerated neighbour continuation with a reduced transient.",
        "mapNeighborTransient" => "Reduced transient crossings or iterations used after the first neighbour-seeded cell in accelerated neighbour continuation.",
        "mapNeighborTileSizeA" => "Optional tile height in parameter-A rows for deterministic tiled neighbour continuation in either neighbour mode.",
        "mapNeighborTileSizeB" => "Optional tile width in parameter-B columns for deterministic tiled neighbour continuation in either neighbour mode.",
        "phaseTimeStart" => "Start time for the fixed-parameter phase-portrait integration.",
        "phaseTimeStop" => "Stop time for the fixed-parameter phase-portrait integration.",
        "phaseTailFraction" => "Fraction of the final trajectory retained in the rendered phase portrait after transients.",
        "phasePoincareCrossings" => "Maximum number of Poincaré section crossings highlighted on the phase portrait.",
        "phaseMaxSavedPoints" => "Maximum number of trajectory samples retained from the ODE solve; set to 0 to keep every saved solver step.",
        # Lyapunov diagram
        "lyapunovSteps" => "Number of parameter samples across the swept interval; the largest Lyapunov exponent is estimated at each one.",
        "lyapunovIterations" => "Renormalized iterations (or Poincaré returns) averaged for each finite-time Lyapunov estimate.",
        "lyapunovTransient" => "Initial iterations or returns discarded before the Lyapunov average begins.",
        "lyapunovPerturbation" => "Initial separation between the two trajectories used to estimate the largest Lyapunov exponent.",
        "lyapunovNeutralTolerance" => "Exponents within this absolute band of zero are treated as neutral/periodic rather than chaotic.",
        "lyapunovDivergenceCutoff" => "Optional state-amplitude limit that aborts a sample if the orbit blows up; leave blank to disable.",
        # Power spectrum
        "spectrumMaxIters" => "Maximum ODE solver steps allowed for the uniformly sampled power-spectrum integration.",
        # Codim-2 (advanced)
        "codim2TrackingTolerance" => "Largest jump in the primary parameter allowed when stitching neighbouring slice candidates into one curve; blank picks a value from the sweep range.",
        "codim2AnchorSecond" => "Secondary-parameter value used to seed curve stitching; blank starts from the middle of the secondary range.",
        "codim2AnchorCandidateIndex" => "Which detected bifurcation point to start from on the anchor slice when several are present (1 = first).",
        "codim2DiagnosticsMaxPoints" => "Maximum branch points sampled per slice when the period-doubling fallback inspects Floquet stability.",
        "codim2FallbackToStabilityFlips" => "If no explicit period-doubling point is detected on a slice, fall back to locating where branch stability flips.",
        # Solver / continuation (advanced)
        "reltol" => "Relative error tolerance for the ODE integrator on continuous systems.",
        "abstol" => "Absolute error tolerance for the ODE integrator on continuous systems.",
        "minCrossingTime" => "Minimum time between accepted Poincaré section crossings, used to reject grazing or duplicate hits.",
        "odeJacobianMethod" => "How continuation builds the Jacobian for continuous systems: finite differences (robust) or variational equations (more accurate).",
        "detectBifurcation" => "Detect and label fold and branch points along continuation branches.",
        "searchMin" => "Lower corner of the state-space box searched for periodic-orbit seeds; blank uses the system default.",
        "searchMax" => "Upper corner of the state-space box searched for periodic-orbit seeds; blank uses the system default.",
        "highPeriodMaxBranchesPerPeriod" => "Branch cap applied only to periods above the high-period split threshold; blank reuses the standard cap.",
        "suggestionSteps" => "Number of coarse samples used by the period scan that proposes continuation seed locations.",
        "suggestionPrecision" => "Orbit-matching tolerance for the period-scan seed suggestion.",
        "branchDiagnosticMaxPoints" => "Maximum branch points evaluated when computing residuals and Floquet multipliers; blank uses every point.",
        "initialPoint" => "Comma-separated full initial state overriding the system default for brute-force, continuation, and atlas runs. Blank uses the system default.",
        "phaseMaxIters" => "Maximum ODE solver steps for the phase-portrait integration; blank uses the solver default.",
        # Caching
        "fileCache" => "Reuse a cached result when the configuration is identical instead of recomputing; disable to force a fresh run.",
        "cacheSalt" => "Optional text mixed into the result-cache key to force a distinct cache entry without changing any other setting.",
        # Basins (advanced)
        "basinsXIndex" => "State coordinate varied along the basins grid's horizontal axis.",
        "basinsYIndex" => "State coordinate varied along the basins grid's vertical axis.",
        "basinsIcTemplate" => "Comma-separated full initial state; the two grid axes overwrite their coordinates and the rest stay fixed. Blank uses the system default.",
        # 2D map (advanced)
        "mapPrecision" => "Orbit-matching tolerance used when detecting each cell's period in the 2D map.",
        "mapIterations" => "Post-transient iterations or section crossings recorded per 2D-map grid cell.",
        "mapInitialPoint" => "Comma-separated full initial state overriding the system default for fixed-seed 2D maps. Blank uses the system default.",
        "mapMultiSeedInitialPoints" => "Extra initial conditions tried per cell in addition to the base map seed to expose coexisting attractors; one state vector per line.",
        "mapLyapunovEnabled" => "Also estimate the largest Lyapunov exponent at every cell during a 2D bifurcation map, enabling the period-map ↔ Lyapunov-field view toggle after the run.",
        "mapLyapunovIterations" => "Renormalized iterations averaged for each cell's Lyapunov estimate. The dedicated Lyapunov-field analysis uses the same setting directly, without first running period classification.",
        "mapLyapunovTransient" => "Initial iterations discarded before each cell's Lyapunov average. The dedicated Lyapunov-field analysis uses the same transient directly from the fixed initial condition.",
        "mapLyapunovPerturbation" => "Initial trajectory separation used for the per-cell Lyapunov estimate.",
        "mapLyapunovNeutralTolerance" => "Exponents within this band of zero are shown as neutral rather than chaotic in the Lyapunov field.",
        "mapReuseNeighborSeeds" => "Legacy compatibility flag for the older neighbour-seed map payload; superseded by the seed-mode selector.",
        # Atlas (advanced)
        "atlasAdaptiveRecon" => "Refine the reconnaissance sweep adaptively, adding samples where orbit closure is uncertain.",
        "atlasAdaptiveReconMaxDepth" => "Maximum recursive depth for adaptive reconnaissance refinement.",
        "atlasAdaptiveReconMaxSamples" => "Upper limit on the extra samples adaptive reconnaissance may add.",
        "atlasAdaptiveReconConfidenceThreshold" => "Reconnaissance samples below this closure confidence trigger adaptive refinement nearby.",
        "atlasAdaptiveReconClosureGradientFactor" => "Sensitivity to closure-error gradients when deciding where to add adaptive reconnaissance samples.",
        "atlasMaxTotalWindows" => "Hard cap on how many candidate periodic windows the atlas will track.",
        "atlasMaxTotalBranches" => "Hard cap on how many continuation branches the atlas will keep in total.",
        "atlasNeighborSeedMaxEntries" => "Maximum number of neighbouring solved windows kept as seed sources.",
        "atlasNeighborSeedMaxPoints" => "Maximum seed points drawn from each neighbouring window.",
        "atlasNeighborSeedMaxDistanceFraction" => "How far away (as a fraction of the parameter span) a neighbour may be and still seed a new window.",
        "atlasBranchSwitchingWindowFraction" => "Parameter window around a detected special point that is searched when probing for child branches.",
        "atlasBranchSwitchingPerturbationScale" => "Size of the state perturbation used to step onto a switched branch.",
        "atlasBranchSwitchingMaxSpecialPoints" => "Maximum detected special points per branch that trigger branch-switching probes.",
        "atlasBranchSwitchingMaxSteps" => "Continuation step cap for each branch-switching probe.",
        "atlasBranchSwitchingMaxSeedCandidates" => "Maximum candidate seeds evaluated per branch-switching probe.",
        "atlasBranchSwitchingMaxBranches" => "Maximum new branches the atlas may add through branch switching.",
    )
end

function _attach_workbench_analysis_option_docs!(schema::Vector{<:AbstractDict{<:AbstractString, <:Any}})
    docs = _workbench_analysis_option_docs()
    for descriptor in schema
        key = _as_string(get(descriptor, "key", ""), "")
        label = _as_string(get(descriptor, "label", key), key)
        doc = get(docs, key, "")
        descriptor["doc"] = isempty(doc) ? "Configure $(lowercase(label)) for the active analysis." : doc
    end
    return schema
end

function _workbench_analysis_option_schema()
    schema = [
        Dict("key" => "bifurcationParam", "label" => "Bifurcation parameter", "type" => "select", "group" => "analysis", "fieldId" => "bifurcationParamField", "inputId" => "bifurcationParam", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "power_spectrum", "skeleton", "basins"], "default" => ""),
        Dict("key" => "linkedBifurcationParams", "label" => "Linked bifurcation parameters", "type" => "multi_select", "group" => "analysis", "fieldId" => "linkedBifurcationParamsField", "inputId" => "linkedBifurcationParams", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "power_spectrum", "skeleton"], "default" => String[]),
        Dict("key" => "paramMin", "label" => "Parameter minimum", "type" => "number", "group" => "analysis", "fieldId" => "paramMinField", "inputId" => "paramMin", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "skeleton"], "default" => 0.0),
        Dict("key" => "paramMax", "label" => "Parameter maximum", "type" => "number", "group" => "analysis", "fieldId" => "paramMaxField", "inputId" => "paramMax", "appliesTo" => ["atlas", "continuation", "brute_force", "lyapunov_diagram", "skeleton"], "default" => 1.0),
        Dict("key" => "periods", "label" => "Periods", "type" => "csv_int", "group" => "analysis", "fieldId" => "periodsField", "inputId" => "periodsInput", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => [1, 2]),
        Dict("key" => "skeletonParams", "label" => "Skeleton parameters", "type" => "csv_number", "group" => "analysis", "fieldId" => "skeletonParamsField", "inputId" => "skeletonParamsInput", "appliesTo" => ["continuation"], "default" => [0.5]),
        Dict("key" => "highPeriodSplitAt", "label" => "High-period split", "type" => "optional_nonnegative_int", "group" => "analysis", "fieldId" => "highPeriodSplitAtField", "inputId" => "highPeriodSplitAt", "appliesTo" => ["continuation"], "default" => 0),
        Dict("key" => "highPeriodSkeletons", "label" => "High-period skeleton parameters", "type" => "csv_number", "group" => "analysis", "fieldId" => "highPeriodSkeletonsField", "inputId" => "highPeriodSkeletons", "appliesTo" => ["continuation"], "default" => Float64[]),
        Dict("key" => "skeletonParam", "label" => "Skeleton parameter", "type" => "optional_number", "group" => "analysis", "fieldId" => "skeletonParamField", "inputId" => "skeletonParamInput", "appliesTo" => ["skeleton"], "default" => nothing),
        Dict("key" => "bfSteps", "label" => "Brute-force steps", "type" => "int", "group" => "brute_force", "fieldId" => "bfStepsField", "inputId" => "bfSteps", "appliesTo" => ["atlas", "brute_force"], "default" => 120),
        Dict("key" => "bfIterations", "label" => "Brute-force iterations", "type" => "int", "group" => "brute_force", "fieldId" => "bfIterationsField", "inputId" => "bfIterations", "appliesTo" => ["atlas", "brute_force"], "default" => 240),
        Dict("key" => "bfTransient", "label" => "Brute-force transient", "type" => "int", "group" => "brute_force", "fieldId" => "bfTransientField", "inputId" => "bfTransient", "appliesTo" => ["atlas", "brute_force"], "default" => 180),
        Dict("key" => "bruteForceGridCache", "label" => "Brute-force cache", "type" => "bool", "group" => "brute_force", "fieldId" => "bruteForceGridCacheField", "inputId" => "bruteForceGridCache", "appliesTo" => ["brute_force"], "default" => true),
        Dict("key" => "lyapunovSteps", "label" => "Lyapunov steps", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovStepsField", "inputId" => "lyapunovSteps", "appliesTo" => ["lyapunov_diagram"], "default" => 160),
        Dict("key" => "lyapunovIterations", "label" => "Lyapunov iterations", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovIterationsField", "inputId" => "lyapunovIterations", "appliesTo" => ["lyapunov_diagram"], "default" => 240),
        Dict("key" => "lyapunovTransient", "label" => "Lyapunov transient", "type" => "int", "group" => "lyapunov", "fieldId" => "lyapunovTransientField", "inputId" => "lyapunovTransient", "appliesTo" => ["lyapunov_diagram"], "default" => 180),
        Dict("key" => "codim2Periods", "label" => "Codim-2 periods", "type" => "csv_int", "group" => "codim2", "fieldId" => "codim2PeriodsField", "inputId" => "codim2PeriodsInput", "appliesTo" => ["codim2_curves"], "default" => [1]),
        Dict("key" => "codim2Kind", "label" => "Codim-2 bifurcation kind", "type" => "select", "group" => "codim2", "fieldId" => "codim2KindField", "inputId" => "codim2Kind", "appliesTo" => ["codim2_curves"], "default" => "pd", "options" => [Dict("value" => "pd", "label" => "Period-doubling"), Dict("value" => "fold", "label" => "Fold"), Dict("value" => "ns", "label" => "Neimark-Sacker / Hopf")]),
        Dict("key" => "codim2EndpointMargin", "label" => "Codim-2 endpoint margin", "type" => "number", "group" => "codim2", "fieldId" => "codim2EndpointMarginField", "inputId" => "codim2EndpointMargin", "appliesTo" => ["codim2_curves"], "default" => 0.0),
        Dict("key" => "codim2TrackingMode", "label" => "Codim-2 tracking mode", "type" => "select", "group" => "codim2", "fieldId" => "codim2TrackingModeField", "inputId" => "codim2TrackingMode", "appliesTo" => ["codim2_curves"], "default" => "nearest", "options" => [Dict("value" => "nearest", "label" => "Track nearest family"), Dict("value" => "minimum", "label" => "Minimum candidate per slice"), Dict("value" => "maximum", "label" => "Maximum candidate per slice")], "advanced" => true),
        Dict("key" => "spectrumParamValues", "label" => "Spectrum parameter values", "type" => "csv_number", "group" => "spectrum", "fieldId" => "spectrumParamValuesField", "inputId" => "spectrumParamValues", "appliesTo" => ["power_spectrum"], "default" => Float64[]),
        Dict("key" => "spectrumTimeStart", "label" => "Spectrum time start", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTimeStartField", "inputId" => "spectrumTimeStart", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 0.0),
        Dict("key" => "spectrumTimeStop", "label" => "Spectrum time stop", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTimeStopField", "inputId" => "spectrumTimeStop", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 20.0),
        Dict("key" => "spectrumDt", "label" => "Spectrum sample dt", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumDtField", "inputId" => "spectrumDt", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 0.01),
        Dict("key" => "spectrumTailFraction", "label" => "Spectrum tail fraction", "type" => "number", "group" => "spectrum", "fieldId" => "spectrumTailFractionField", "inputId" => "spectrumTailFraction", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 0.6),
        Dict("key" => "spectrumStateIndex", "label" => "Spectrum state index", "type" => "int", "group" => "spectrum", "fieldId" => "spectrumStateIndexField", "inputId" => "spectrumStateIndex", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 1),
        Dict("key" => "spectrumWindow", "label" => "Spectrum window", "type" => "select", "group" => "spectrum", "fieldId" => "spectrumWindowField", "inputId" => "spectrumWindow", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => "hann", "options" => [Dict("value" => "hann", "label" => "Hann"), Dict("value" => "none", "label" => "None")]),
        Dict("key" => "solver", "label" => "Solver", "type" => "select", "group" => "solver", "fieldId" => "solverField", "inputId" => "solverSelect", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "power_spectrum", "skeleton"], "systemKinds" => ["continuous"], "default" => "auto"),
        Dict("key" => "nInitial", "label" => "Initial seeds", "type" => "int", "group" => "solver", "fieldId" => "nInitialField", "inputId" => "nInitial", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 8),
        Dict("key" => "maxBranchesPerPeriod", "label" => "Max branches per period", "type" => "int", "group" => "continuation", "fieldId" => "maxBranchesPerPeriodField", "inputId" => "maxBranchesPerPeriod", "appliesTo" => ["continuation"], "default" => 3),
        Dict("key" => "ds", "label" => "Initial step size", "type" => "number", "group" => "continuation", "fieldId" => "dsField", "inputId" => "ds", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 0.01),
        Dict("key" => "dsmax", "label" => "Max step size", "type" => "number", "group" => "continuation", "fieldId" => "dsmaxField", "inputId" => "dsmax", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 0.05),
        Dict("key" => "dsmin", "label" => "Min step size", "type" => "number", "group" => "continuation", "fieldId" => "dsminField", "inputId" => "dsmin", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 1e-6),
        Dict("key" => "maxSteps", "label" => "Max continuation steps", "type" => "int", "group" => "continuation", "fieldId" => "maxStepsField", "inputId" => "maxSteps", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 600),
        Dict("key" => "palcAggressiveness", "label" => "PALC aggressiveness", "type" => "number", "group" => "continuation", "fieldId" => "palcAggressivenessField", "inputId" => "palcAggressiveness", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => 0.5),
        Dict("key" => "reseedEnabled", "label" => "Enable reseeding", "type" => "bool", "group" => "continuation", "fieldId" => "reseedEnabledField", "inputId" => "reseedEnabled", "appliesTo" => ["atlas", "continuation"], "default" => true),
        Dict("key" => "reseedMaxAttempts", "label" => "Reseed attempts", "type" => "int", "group" => "continuation", "fieldId" => "reseedMaxAttemptsField", "inputId" => "reseedMaxAttempts", "appliesTo" => ["atlas", "continuation"], "default" => 3),
        Dict("key" => "reseedSkeletonInitial", "label" => "Reseed skeleton initials", "type" => "int", "group" => "continuation", "fieldId" => "reseedSkeletonInitialField", "inputId" => "reseedSkeletonInitial", "appliesTo" => ["atlas", "continuation"], "default" => 10),
        Dict("key" => "newtonTol", "label" => "Continuation Newton tolerance", "type" => "number", "group" => "continuation", "fieldId" => "newtonTolField", "inputId" => "newtonTol", "appliesTo" => ["atlas", "continuation"], "default" => 1e-8),
        Dict("key" => "newtonMaxIter", "label" => "Continuation Newton max iterations", "type" => "int", "group" => "continuation", "fieldId" => "newtonMaxIterField", "inputId" => "newtonMaxIter", "appliesTo" => ["atlas", "continuation"], "default" => 30),
        Dict("key" => "tol", "label" => "Skeleton Newton tolerance", "type" => "number", "group" => "solver", "fieldId" => "tolField", "inputId" => "tol", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 1e-8),
        Dict("key" => "maxIter", "label" => "Skeleton Newton max iterations", "type" => "int", "group" => "solver", "fieldId" => "maxIterField", "inputId" => "maxIter", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => 40),
        Dict("key" => "fdStep", "label" => "Finite-difference step", "type" => "number", "group" => "solver", "fieldId" => "fdStepField", "inputId" => "fdStep", "appliesTo" => ["atlas", "continuation", "skeleton"], "systemKinds" => ["continuous"], "default" => 1e-6),
        Dict("key" => "signatureParamTol", "label" => "Signature parameter tolerance", "type" => "number", "group" => "continuation", "fieldId" => "signatureParamTolField", "inputId" => "signatureParamTol", "appliesTo" => ["continuation"], "default" => 1e-2),
        Dict("key" => "signatureStateTol", "label" => "Signature state tolerance", "type" => "number", "group" => "continuation", "fieldId" => "signatureStateTolField", "inputId" => "signatureStateTol", "appliesTo" => ["continuation"], "default" => 0.5),
        Dict("key" => "atlasMaxPeriod", "label" => "Atlas max period", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasMaxPeriodField", "inputId" => "atlasMaxPeriod", "appliesTo" => ["atlas"], "default" => 4),
        Dict("key" => "atlasReconSteps", "label" => "Atlas reconnaissance steps", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasReconStepsField", "inputId" => "atlasReconSteps", "appliesTo" => ["atlas"], "default" => 60),
        Dict("key" => "atlasReconPrecision", "label" => "Atlas reconnaissance precision", "type" => "optional_positive_number", "group" => "atlas", "fieldId" => "atlasReconPrecisionField", "inputId" => "atlasReconPrecision", "appliesTo" => ["atlas"], "defaultByKind" => Dict("continuous" => 1e-3, "discrete" => 1e-4)),
        Dict("key" => "atlasWindowMinSupport", "label" => "Atlas window min support", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasWindowMinSupportField", "inputId" => "atlasWindowMinSupport", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasWindowMergeGap", "label" => "Atlas window merge gap", "type" => "optional_nonnegative_int", "group" => "atlas", "fieldId" => "atlasWindowMergeGapField", "inputId" => "atlasWindowMergeGap", "appliesTo" => ["atlas"], "default" => 1),
        Dict("key" => "atlasSeedPointsPerWindow", "label" => "Atlas seed points per window", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasSeedPointsPerWindowField", "inputId" => "atlasSeedPointsPerWindow", "appliesTo" => ["atlas"], "default" => 4),
        Dict("key" => "atlasSeedBoxPadding", "label" => "Atlas seed box padding", "type" => "optional_positive_number", "group" => "atlas", "fieldId" => "atlasSeedBoxPaddingField", "inputId" => "atlasSeedBoxPadding", "appliesTo" => ["atlas"], "default" => 0.15),
        Dict("key" => "atlasSkeletonRetryBudget", "label" => "Atlas skeleton retry budget", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasSkeletonRetryBudgetField", "inputId" => "atlasSkeletonRetryBudget", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasContinuationRetryBudget", "label" => "Atlas continuation retry budget", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasContinuationRetryBudgetField", "inputId" => "atlasContinuationRetryBudget", "appliesTo" => ["atlas"], "default" => 3),
        Dict("key" => "atlasMaxRefinementDepth", "label" => "Atlas max refinement depth", "type" => "optional_positive_int", "group" => "atlas", "fieldId" => "atlasMaxRefinementDepthField", "inputId" => "atlasMaxRefinementDepth", "appliesTo" => ["atlas"], "default" => 2),
        Dict("key" => "atlasCoverageThreshold", "label" => "Atlas coverage threshold", "type" => "optional_positive_number", "group" => "atlas", "fieldId" => "atlasCoverageThresholdField", "inputId" => "atlasCoverageThreshold", "appliesTo" => ["atlas"], "default" => 0.75),
        Dict("key" => "atlasBranchSwitching", "label" => "Atlas branch switching", "type" => "bool", "group" => "atlas", "fieldId" => "atlasBranchSwitchingField", "inputId" => "atlasBranchSwitching", "appliesTo" => ["atlas"], "default" => true),
        Dict("key" => "atlasTimeBudget", "label" => "Atlas time budget", "type" => "optional_number", "group" => "atlas", "fieldId" => "atlasTimeBudgetField", "inputId" => "atlasTimeBudget", "appliesTo" => ["atlas"], "default" => nothing),
        Dict("key" => "threaded", "label" => "Threaded", "type" => "bool", "group" => "solver", "fieldId" => "threadedToggleField", "inputId" => "threadedToggle", "appliesTo" => ["atlas", "continuation", "skeleton", "codim2_curves"], "default" => Threads.nthreads() > 1),
        Dict("key" => "reuseNeighborSeeds", "label" => "Reuse neighbor seeds", "type" => "bool", "group" => "continuation", "fieldId" => "reuseNeighborSeedsField", "inputId" => "reuseNeighborSeeds", "appliesTo" => ["atlas", "continuation"], "systemKinds" => ["continuous"], "default" => false),
        Dict("key" => "trimToMinimalPeriod", "label" => "Trim to minimal period", "type" => "bool", "group" => "continuation", "fieldId" => "trimToMinimalPeriodField", "inputId" => "trimToMinimalPeriod", "appliesTo" => ["continuation"], "default" => false),
        Dict("key" => "basinsBifParam", "label" => "Basins parameter", "type" => "optional_number", "group" => "basins", "fieldId" => "basinsBifParamField", "inputId" => "basinsBifParam", "appliesTo" => ["basins"], "default" => nothing),
        Dict("key" => "gridXMin", "label" => "Grid x minimum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridXMinField", "inputId" => "gridXMin", "appliesTo" => ["basins"], "default" => -2.0),
        Dict("key" => "gridXMax", "label" => "Grid x maximum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridXMaxField", "inputId" => "gridXMax", "appliesTo" => ["basins"], "default" => 2.0),
        Dict("key" => "gridXSteps", "label" => "Grid x steps", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "gridXStepsField", "inputId" => "gridXSteps", "appliesTo" => ["basins"], "default" => 40),
        Dict("key" => "gridYMin", "label" => "Grid y minimum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridYMinField", "inputId" => "gridYMin", "appliesTo" => ["basins"], "default" => -2.0),
        Dict("key" => "gridYMax", "label" => "Grid y maximum", "type" => "optional_number", "group" => "basins", "fieldId" => "gridYMaxField", "inputId" => "gridYMax", "appliesTo" => ["basins"], "default" => 2.0),
        Dict("key" => "gridYSteps", "label" => "Grid y steps", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "gridYStepsField", "inputId" => "gridYSteps", "appliesTo" => ["basins"], "default" => 40),
        Dict("key" => "basinsMaxPeriod", "label" => "Basins max period", "type" => "optional_positive_int", "group" => "basins", "fieldId" => "basinsMaxPeriodField", "inputId" => "basinsMaxPeriod", "appliesTo" => ["basins"], "default" => 8),
        Dict("key" => "basinsPrecision", "label" => "Basins precision", "type" => "optional_positive_number", "group" => "basins", "fieldId" => "basinsPrecisionField", "inputId" => "basinsPrecision", "appliesTo" => ["basins"], "default" => 1e-4),
        Dict("key" => "basinsGridCache", "label" => "Basins cache", "type" => "bool", "group" => "basins", "fieldId" => "basinsGridCacheField", "inputId" => "basinsGridCache", "appliesTo" => ["basins"], "default" => true),
        Dict("key" => "mapAParam", "label" => "Map parameter A", "type" => "select", "group" => "map", "fieldId" => "mapAParamField", "inputId" => "mapAParam", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => ""),
        Dict("key" => "mapBParam", "label" => "Map parameter B", "type" => "select", "group" => "map", "fieldId" => "mapBParamField", "inputId" => "mapBParam", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => ""),
        Dict("key" => "mapALinkedParams", "label" => "Map linked parameters A", "type" => "multi_select", "group" => "map", "fieldId" => "mapALinkedParamsField", "inputId" => "mapALinkedParams", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => String[]),
        Dict("key" => "mapBLinkedParams", "label" => "Map linked parameters B", "type" => "multi_select", "group" => "map", "fieldId" => "mapBLinkedParamsField", "inputId" => "mapBLinkedParams", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => String[]),
        Dict("key" => "mapAMin", "label" => "Map A minimum", "type" => "optional_number", "group" => "map", "fieldId" => "mapAMinField", "inputId" => "mapAMin", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 0.0),
        Dict("key" => "mapAMax", "label" => "Map A maximum", "type" => "optional_number", "group" => "map", "fieldId" => "mapAMaxField", "inputId" => "mapAMax", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 1.0),
        Dict("key" => "mapASteps", "label" => "Map A steps", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapAStepsField", "inputId" => "mapASteps", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 30),
        Dict("key" => "mapBMin", "label" => "Map B minimum", "type" => "optional_number", "group" => "map", "fieldId" => "mapBMinField", "inputId" => "mapBMin", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 0.0),
        Dict("key" => "mapBMax", "label" => "Map B maximum", "type" => "optional_number", "group" => "map", "fieldId" => "mapBMaxField", "inputId" => "mapBMax", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 1.0),
        Dict("key" => "mapBSteps", "label" => "Map B steps", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapBStepsField", "inputId" => "mapBSteps", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => 30),
        Dict("key" => "mapMaxPeriod", "label" => "Map max period", "type" => "optional_positive_int", "group" => "map", "fieldId" => "mapMaxPeriodField", "inputId" => "mapMaxPeriod", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => 8),
        Dict("key" => "mapDivergenceBailout", "label" => "Map divergence bailout", "type" => "bool", "group" => "map", "fieldId" => "mapDivergenceBailoutField", "inputId" => "mapDivergenceBailout", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => false),
        Dict("key" => "mapAmplitudeCutoff", "label" => "Map amplitude cutoff", "type" => "optional_positive_number", "group" => "map", "fieldId" => "mapAmplitudeCutoffField", "inputId" => "mapAmplitudeCutoff", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapDivergenceBailout", "equals" => true), "default" => 500.0),
        Dict("key" => "mapGridCache", "label" => "Map cache", "type" => "bool", "group" => "map", "fieldId" => "mapGridCacheField", "inputId" => "mapGridCache", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "default" => true),
        Dict("key" => "mapAdaptiveRefinement", "label" => "Map adaptive refinement", "type" => "bool", "group" => "map", "fieldId" => "mapAdaptiveRefinementField", "inputId" => "mapAdaptiveRefinement", "appliesTo" => ["bifurcation_map"], "default" => false),
        Dict("key" => "mapAdaptiveBudget", "label" => "Map adaptive budget", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapAdaptiveBudgetField", "inputId" => "mapAdaptiveBudget", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => nothing),
        Dict("key" => "mapAdaptiveMaxDepth", "label" => "Map adaptive max depth", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapAdaptiveMaxDepthField", "inputId" => "mapAdaptiveMaxDepth", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => 1),
        Dict("key" => "mapAdaptiveMinConfidence", "label" => "Map adaptive min confidence", "type" => "optional_number", "group" => "map", "fieldId" => "mapAdaptiveMinConfidenceField", "inputId" => "mapAdaptiveMinConfidence", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => nothing),
        Dict("key" => "mapAdaptiveConfidenceDelta", "label" => "Map adaptive confidence delta", "type" => "optional_number", "group" => "map", "fieldId" => "mapAdaptiveConfidenceDeltaField", "inputId" => "mapAdaptiveConfidenceDelta", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapAdaptiveRefinement", "equals" => true), "default" => nothing),
        Dict("key" => "mapSeedMode", "label" => "Map seed mode", "type" => "select", "group" => "map", "fieldId" => "mapSeedModeField", "inputId" => "mapSeedMode", "appliesTo" => ["bifurcation_map"], "default" => "fixed"),
        Dict("key" => "mapNeighborTransient", "label" => "Neighbor transient", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTransientField", "inputId" => "mapNeighborTransient", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapSeedMode", "equals" => "neighbor_accelerated"), "default" => nothing),
        Dict("key" => "mapNeighborTileSizeA", "label" => "Neighbor tile size A", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTileSizeAField", "inputId" => "mapNeighborTileSizeA", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapSeedMode", "in" => ["neighbor_full", "neighbor_accelerated"]), "default" => nothing),
        Dict("key" => "mapNeighborTileSizeB", "label" => "Neighbor tile size B", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapNeighborTileSizeBField", "inputId" => "mapNeighborTileSizeB", "appliesTo" => ["bifurcation_map"], "dependsOn" => Dict("key" => "mapSeedMode", "in" => ["neighbor_full", "neighbor_accelerated"]), "default" => nothing),
        Dict("key" => "mapReuseNeighborSeeds", "label" => "Map reuse neighbor seeds", "type" => "bool", "group" => "map", "fieldId" => "mapReuseNeighborSeedsField", "inputId" => "mapReuseNeighborSeeds", "appliesTo" => ["bifurcation_map"], "default" => false, "compatOnly" => true),
        Dict("key" => "phaseTimeStart", "label" => "Phase time start", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTimeStartField", "inputId" => "phaseTimeStart", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 0.0),
        Dict("key" => "phaseTimeStop", "label" => "Phase time stop", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTimeStopField", "inputId" => "phaseTimeStop", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 1.0),
        Dict("key" => "phaseTailFraction", "label" => "Phase tail fraction", "type" => "optional_number", "group" => "phase", "fieldId" => "phaseTailFractionField", "inputId" => "phaseTailFraction", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 0.35),
        Dict("key" => "phasePoincareCrossings", "label" => "Phase Poincare crossings", "type" => "optional_positive_int", "group" => "phase", "fieldId" => "phasePoincareCrossingsField", "inputId" => "phasePoincareCrossings", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 50),
        Dict("key" => "phaseMaxSavedPoints", "label" => "Phase max saved points", "type" => "optional_nonnegative_int", "group" => "phase", "fieldId" => "phaseMaxSavedPointsField", "inputId" => "phaseMaxSavedPoints", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => 5000),
        Dict("key" => "fileCache", "label" => "File cache", "type" => "bool", "group" => "analysis", "fieldId" => "fileCacheField", "inputId" => "fileCache", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "default" => true, "advanced" => true),
        Dict("key" => "cacheSalt", "label" => "Cache salt", "type" => "string", "group" => "analysis", "fieldId" => "cacheSaltField", "inputId" => "cacheSalt", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "default" => "", "advanced" => true),
        Dict("key" => "reltol", "label" => "ODE relative tolerance", "type" => "number", "group" => "solver", "fieldId" => "reltolField", "inputId" => "reltol", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "abstol", "label" => "ODE absolute tolerance", "type" => "number", "group" => "solver", "fieldId" => "abstolField", "inputId" => "abstol", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "systemKinds" => ["continuous"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "minCrossingTime", "label" => "Minimum crossing time", "type" => "number", "group" => "solver", "fieldId" => "minCrossingTimeField", "inputId" => "minCrossingTime", "appliesTo" => ["atlas", "continuation", "codim2_curves", "brute_force", "lyapunov_diagram", "lyapunov_field", "phase_portrait", "power_spectrum", "skeleton", "basins", "bifurcation_map"], "systemKinds" => ["continuous"], "default" => 1e-6, "advanced" => true),
        Dict("key" => "odeJacobianMethod", "label" => "ODE Jacobian method", "type" => "select", "group" => "continuation", "fieldId" => "odeJacobianMethodField", "inputId" => "odeJacobianMethod", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "systemKinds" => ["continuous"], "default" => "finite_difference", "options" => [Dict("value" => "finite_difference", "label" => "Finite difference"), Dict("value" => "variational", "label" => "Variational")], "advanced" => true),
        Dict("key" => "detectBifurcation", "label" => "Detect bifurcation points", "type" => "bool", "group" => "continuation", "fieldId" => "detectBifurcationField", "inputId" => "detectBifurcation", "appliesTo" => ["atlas", "continuation", "codim2_curves"], "default" => true, "advanced" => true),
        Dict("key" => "searchMin", "label" => "Search minimum", "type" => "vector", "group" => "skeleton", "fieldId" => "searchMinField", "inputId" => "searchMin", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "searchMax", "label" => "Search maximum", "type" => "vector", "group" => "skeleton", "fieldId" => "searchMaxField", "inputId" => "searchMax", "appliesTo" => ["atlas", "continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "highPeriodMaxBranchesPerPeriod", "label" => "High-period max branches", "type" => "optional_positive_int", "group" => "continuation", "fieldId" => "highPeriodMaxBranchesPerPeriodField", "inputId" => "highPeriodMaxBranchesPerPeriod", "appliesTo" => ["continuation"], "default" => nothing, "advanced" => true),
        Dict("key" => "suggestionSteps", "label" => "Suggestion steps", "type" => "optional_nonnegative_int", "group" => "skeleton", "fieldId" => "suggestionStepsField", "inputId" => "suggestionSteps", "appliesTo" => ["continuation", "skeleton"], "default" => nothing, "advanced" => true),
        Dict("key" => "suggestionPrecision", "label" => "Suggestion precision", "type" => "optional_positive_number", "group" => "skeleton", "fieldId" => "suggestionPrecisionField", "inputId" => "suggestionPrecision", "appliesTo" => ["continuation", "skeleton"], "defaultByKind" => Dict("continuous" => 1e-3, "discrete" => 1e-4), "advanced" => true),
        Dict("key" => "branchDiagnosticMaxPoints", "label" => "Branch diagnostic max points", "type" => "optional_positive_int", "group" => "continuation", "fieldId" => "branchDiagnosticMaxPointsField", "inputId" => "branchDiagnosticMaxPoints", "appliesTo" => ["atlas", "continuation"], "default" => nothing, "advanced" => true),
        Dict("key" => "initialPoint", "label" => "Initial-point override", "type" => "vector", "group" => "analysis", "fieldId" => "initialPointField", "inputId" => "initialPoint", "appliesTo" => ["atlas", "continuation", "brute_force"], "default" => nothing, "advanced" => true),
        Dict("key" => "phaseMaxIters", "label" => "Phase max iterations", "type" => "optional_positive_int", "group" => "phase", "fieldId" => "phaseMaxItersField", "inputId" => "phaseMaxIters", "appliesTo" => ["phase_portrait"], "systemKinds" => ["continuous"], "default" => nothing, "advanced" => true),
        Dict("key" => "basinsXIndex", "label" => "Basins x index", "type" => "int", "group" => "basins", "fieldId" => "basinsXIndexField", "inputId" => "basinsXIndex", "appliesTo" => ["basins"], "default" => 1, "advanced" => true),
        Dict("key" => "basinsYIndex", "label" => "Basins y index", "type" => "int", "group" => "basins", "fieldId" => "basinsYIndexField", "inputId" => "basinsYIndex", "appliesTo" => ["basins"], "default" => 2, "advanced" => true),
        Dict("key" => "basinsIcTemplate", "label" => "Basins initial-condition template", "type" => "vector", "group" => "basins", "fieldId" => "basinsIcTemplateField", "inputId" => "basinsIcTemplate", "appliesTo" => ["basins"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapPrecision", "label" => "Map precision", "type" => "number", "group" => "map", "fieldId" => "mapPrecisionField", "inputId" => "mapPrecision", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => 1e-4, "advanced" => true),
        Dict("key" => "mapIterations", "label" => "Map iterations", "type" => "int", "group" => "map", "fieldId" => "mapIterationsField", "inputId" => "mapIterations", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => 240, "advanced" => true),
        Dict("key" => "mapInitialPoint", "label" => "Map initial-point override", "type" => "vector", "group" => "map", "fieldId" => "mapInitialPointField", "inputId" => "mapInitialPoint", "appliesTo" => ["bifurcation_map", "lyapunov_field"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapMultiSeedInitialPoints", "label" => "Map multi-seed initial points", "type" => "matrix", "group" => "map", "fieldId" => "mapMultiSeedInitialPointsField", "inputId" => "mapMultiSeedInitialPoints", "appliesTo" => ["bifurcation_map"], "default" => nothing, "advanced" => true),
        Dict("key" => "mapLyapunovEnabled", "label" => "Map Lyapunov overlay", "type" => "bool", "group" => "map", "fieldId" => "mapLyapunovEnabledField", "inputId" => "mapLyapunovEnabled", "appliesTo" => ["bifurcation_map", "codim2_curves"], "default" => false, "advanced" => true),
        Dict("key" => "mapLyapunovIterations", "label" => "Map Lyapunov iterations", "type" => "int", "group" => "map", "fieldId" => "mapLyapunovIterationsField", "inputId" => "mapLyapunovIterations", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 0, "advanced" => true),
        Dict("key" => "mapLyapunovTransient", "label" => "Map Lyapunov transient", "type" => "optional_nonnegative_int", "group" => "map", "fieldId" => "mapLyapunovTransientField", "inputId" => "mapLyapunovTransient", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => nothing, "advanced" => true),
        Dict("key" => "mapLyapunovPerturbation", "label" => "Map Lyapunov perturbation", "type" => "number", "group" => "map", "fieldId" => "mapLyapunovPerturbationField", "inputId" => "mapLyapunovPerturbation", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 1e-8, "advanced" => true),
        Dict("key" => "mapLyapunovNeutralTolerance", "label" => "Map Lyapunov neutral tolerance", "type" => "number", "group" => "map", "fieldId" => "mapLyapunovNeutralToleranceField", "inputId" => "mapLyapunovNeutralTolerance", "appliesTo" => ["bifurcation_map", "lyapunov_field", "codim2_curves"], "dependsOn" => Dict("key" => "mapLyapunovEnabled", "equals" => true), "default" => 1e-3, "advanced" => true),
        Dict("key" => "lyapunovPerturbation", "label" => "Lyapunov perturbation", "type" => "number", "group" => "lyapunov", "fieldId" => "lyapunovPerturbationField", "inputId" => "lyapunovPerturbation", "appliesTo" => ["lyapunov_diagram"], "default" => 1e-8, "advanced" => true),
        Dict("key" => "lyapunovNeutralTolerance", "label" => "Lyapunov neutral tolerance", "type" => "number", "group" => "lyapunov", "fieldId" => "lyapunovNeutralToleranceField", "inputId" => "lyapunovNeutralTolerance", "appliesTo" => ["lyapunov_diagram"], "default" => 1e-3, "advanced" => true),
        Dict("key" => "lyapunovDivergenceCutoff", "label" => "Lyapunov divergence cutoff", "type" => "optional_positive_number", "group" => "lyapunov", "fieldId" => "lyapunovDivergenceCutoffField", "inputId" => "lyapunovDivergenceCutoff", "appliesTo" => ["lyapunov_diagram"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2TrackingTolerance", "label" => "Codim-2 tracking tolerance", "type" => "optional_positive_number", "group" => "codim2", "fieldId" => "codim2TrackingToleranceField", "inputId" => "codim2TrackingTolerance", "appliesTo" => ["codim2_curves"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2AnchorSecond", "label" => "Codim-2 anchor second value", "type" => "optional_number", "group" => "codim2", "fieldId" => "codim2AnchorSecondField", "inputId" => "codim2AnchorSecond", "appliesTo" => ["codim2_curves"], "default" => nothing, "advanced" => true),
        Dict("key" => "codim2AnchorCandidateIndex", "label" => "Codim-2 anchor candidate index", "type" => "int", "group" => "codim2", "fieldId" => "codim2AnchorCandidateIndexField", "inputId" => "codim2AnchorCandidateIndex", "appliesTo" => ["codim2_curves"], "default" => 1, "advanced" => true),
        Dict("key" => "codim2DiagnosticsMaxPoints", "label" => "Codim-2 diagnostics max points", "type" => "optional_nonnegative_int", "group" => "codim2", "fieldId" => "codim2DiagnosticsMaxPointsField", "inputId" => "codim2DiagnosticsMaxPoints", "appliesTo" => ["codim2_curves"], "default" => 200, "advanced" => true),
        Dict("key" => "codim2FallbackToStabilityFlips", "label" => "Codim-2 fallback to stability flips", "type" => "bool", "group" => "codim2", "fieldId" => "codim2FallbackToStabilityFlipsField", "inputId" => "codim2FallbackToStabilityFlips", "appliesTo" => ["codim2_curves"], "default" => true, "advanced" => true),
        Dict("key" => "spectrumMaxIters", "label" => "Spectrum max iterations", "type" => "optional_positive_int", "group" => "spectrum", "fieldId" => "spectrumMaxItersField", "inputId" => "spectrumMaxIters", "appliesTo" => ["power_spectrum"], "systemKinds" => ["continuous"], "default" => 10_000_000, "advanced" => true),
        Dict("key" => "atlasAdaptiveRecon", "label" => "Adaptive reconnaissance", "type" => "bool", "group" => "atlas", "fieldId" => "atlasAdaptiveReconField", "inputId" => "atlasAdaptiveRecon", "appliesTo" => ["atlas"], "default" => false, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconMaxDepth", "label" => "Adaptive reconnaissance max depth", "type" => "int", "group" => "atlas", "fieldId" => "atlasAdaptiveReconMaxDepthField", "inputId" => "atlasAdaptiveReconMaxDepth", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 1, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconMaxSamples", "label" => "Adaptive reconnaissance max samples", "type" => "int", "group" => "atlas", "fieldId" => "atlasAdaptiveReconMaxSamplesField", "inputId" => "atlasAdaptiveReconMaxSamples", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 24, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconConfidenceThreshold", "label" => "Adaptive reconnaissance confidence threshold", "type" => "number", "group" => "atlas", "fieldId" => "atlasAdaptiveReconConfidenceThresholdField", "inputId" => "atlasAdaptiveReconConfidenceThreshold", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 0.35, "advanced" => true),
        Dict("key" => "atlasAdaptiveReconClosureGradientFactor", "label" => "Adaptive reconnaissance closure-gradient factor", "type" => "number", "group" => "atlas", "fieldId" => "atlasAdaptiveReconClosureGradientFactorField", "inputId" => "atlasAdaptiveReconClosureGradientFactor", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasAdaptiveRecon", "equals" => true), "default" => 0.75, "advanced" => true),
        Dict("key" => "atlasMaxTotalWindows", "label" => "Atlas max total windows", "type" => "int", "group" => "atlas", "fieldId" => "atlasMaxTotalWindowsField", "inputId" => "atlasMaxTotalWindows", "appliesTo" => ["atlas"], "default" => 64, "advanced" => true),
        Dict("key" => "atlasMaxTotalBranches", "label" => "Atlas max total branches", "type" => "int", "group" => "atlas", "fieldId" => "atlasMaxTotalBranchesField", "inputId" => "atlasMaxTotalBranches", "appliesTo" => ["atlas"], "default" => 128, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxEntries", "label" => "Atlas neighbor-seed max entries", "type" => "int", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxEntriesField", "inputId" => "atlasNeighborSeedMaxEntries", "appliesTo" => ["atlas"], "default" => 64, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxPoints", "label" => "Atlas neighbor-seed max points", "type" => "int", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxPointsField", "inputId" => "atlasNeighborSeedMaxPoints", "appliesTo" => ["atlas"], "default" => 8, "advanced" => true),
        Dict("key" => "atlasNeighborSeedMaxDistanceFraction", "label" => "Atlas neighbor-seed max distance fraction", "type" => "number", "group" => "atlas", "fieldId" => "atlasNeighborSeedMaxDistanceFractionField", "inputId" => "atlasNeighborSeedMaxDistanceFraction", "appliesTo" => ["atlas"], "default" => 0.15, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingWindowFraction", "label" => "Atlas branch-switching window fraction", "type" => "number", "group" => "atlas", "fieldId" => "atlasBranchSwitchingWindowFractionField", "inputId" => "atlasBranchSwitchingWindowFraction", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 0.08, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingPerturbationScale", "label" => "Atlas branch-switching perturbation scale", "type" => "number", "group" => "atlas", "fieldId" => "atlasBranchSwitchingPerturbationScaleField", "inputId" => "atlasBranchSwitchingPerturbationScale", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 1e-3, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSpecialPoints", "label" => "Atlas branch-switching max special points", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxSpecialPointsField", "inputId" => "atlasBranchSwitchingMaxSpecialPoints", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 4, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSteps", "label" => "Atlas branch-switching max steps", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxStepsField", "inputId" => "atlasBranchSwitchingMaxSteps", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 120, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxSeedCandidates", "label" => "Atlas branch-switching max seed candidates", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxSeedCandidatesField", "inputId" => "atlasBranchSwitchingMaxSeedCandidates", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 6, "advanced" => true),
        Dict("key" => "atlasBranchSwitchingMaxBranches", "label" => "Atlas branch-switching max branches", "type" => "int", "group" => "atlas", "fieldId" => "atlasBranchSwitchingMaxBranchesField", "inputId" => "atlasBranchSwitchingMaxBranches", "appliesTo" => ["atlas"], "dependsOn" => Dict("key" => "atlasBranchSwitching", "equals" => true), "default" => 4, "advanced" => true),
    ]
    return _attach_workbench_analysis_option_docs!(schema)
end

function _workbench_schema_default_run_config(kind::AbstractString)
    defaults = Dict{String, Any}()
    for descriptor in _workbench_analysis_option_schema()
        key = get(descriptor, "key", nothing)
        isnothing(key) && continue
        haskey(descriptor, "default") || haskey(descriptor, "defaultByKind") || continue
        value = if haskey(descriptor, "defaultByKind")
            defaults_by_kind = get(descriptor, "defaultByKind", Dict{String, Any}())
            deepcopy(get(defaults_by_kind, kind, get(descriptor, "default", nothing)))
        else
            deepcopy(get(descriptor, "default", nothing))
        end
        defaults[String(key)] = value
    end
    return defaults
end

function _default_lyapunov_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    param_name = _as_string(get(defaults, "bifurcationParam", "the selected parameter"), "the selected parameter")
    param_min = get(defaults, "paramMin", nothing)
    param_max = get(defaults, "paramMax", nothing)
    interval_note = isnothing(param_min) || isnothing(param_max) ? "" : " over $(param_name) ∈ [$(param_min), $(param_max)]"
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-lyapunov-default",
        "label" => "Lyapunov: largest exponent sweep",
        "description" => "Estimate the largest Lyapunov exponent along the current default bifurcation sweep$(interval_note).",
        "analysisType" => "lyapunov_diagram",
        "runConfig" => Dict{String, Any}()
    )
end

function _default_lyapunov_field_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    a_param = _as_string(get(defaults, "mapAParam", "parameter A"), "parameter A")
    b_param = _as_string(get(defaults, "mapBParam", "parameter B"), "parameter B")
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-lyapunov-field-default",
        "label" => "Lyapunov field: direct 2D sweep",
        "description" => "Estimate the largest Lyapunov exponent directly over the default $(a_param) vs $(b_param) parameter plane without first computing a period map.",
        "analysisType" => "lyapunov_field",
        "runConfig" => Dict{String, Any}()
    )
end

function _default_codim2_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    a_param = _as_string(get(defaults, "mapAParam", "parameter A"), "parameter A")
    b_param = _as_string(get(defaults, "mapBParam", "parameter B"), "parameter B")
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-codim2-default",
        "label" => "Codim-2: traced curve overlay",
        "description" => "Trace codimension-2 curves over the $(a_param) vs $(b_param) heatmap using the current default map window.",
        "analysisType" => "codim2_curves",
        "runConfig" => Dict{String, Any}()
    )
end

function _default_power_spectrum_preset(spec::AbstractDict{<:AbstractString, <:Any})
    defaults = _plain(get(spec, "analysisDefaults", Dict{String, Any}()))
    param_name = _as_string(get(defaults, "bifurcationParam", "the selected parameter"), "the selected parameter")
    return Dict(
        "id" => "$(_as_string(get(spec, "id", "system"), "system"))-power-spectrum-default",
        "label" => "Power spectrum: time tail + FFT",
        "description" => "Integrate the current fixed-parameter state and show the retained time tail plus one-sided FFT spectrum. Add explicit $(param_name) values to compare a few parameter points in one run.",
        "analysisType" => "power_spectrum",
        "runConfig" => Dict{String, Any}()
    )
end

function _apply_workbench_extended_analysis_support!(specs::Vector{<:AbstractDict{<:AbstractString, <:Any}})
    for spec in specs
        supported = unique!(filter(!isempty, [lowercase(strip(_as_string(item, ""))) for item in get(spec, "supportedAnalyses", String[])]))
        if "lyapunov_diagram" ∉ supported
            push!(supported, "lyapunov_diagram")
        end
        defaults = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(get(spec, "analysisDefaults", Dict{String, Any}())))
        param_defaults = _jsonish_dict(get(defaults, "analysisParams", Dict{String, Any}()))
        has_two_params = length(param_defaults) >= 2
        if has_two_params && "lyapunov_field" ∉ supported
            push!(supported, "lyapunov_field")
        end
        if has_two_params && "continuation" in supported && "bifurcation_map" in supported && "codim2_curves" ∉ supported
            push!(supported, "codim2_curves")
        end
        if _as_string(get(spec, "kind", "discrete"), "discrete") == "continuous" && "power_spectrum" ∉ supported
            push!(supported, "power_spectrum")
        end
        unique!(supported)
        spec["supportedAnalyses"] = supported

        defaults["lyapunovSteps"] = get(defaults, "lyapunovSteps", _as_int(get(defaults, "bfSteps", 160), 160))
        defaults["lyapunovIterations"] = get(defaults, "lyapunovIterations", _as_int(get(defaults, "bfIterations", 240), 240))
        defaults["lyapunovTransient"] = get(defaults, "lyapunovTransient", _as_int(get(defaults, "bfTransient", 180), 180))
        defaults["mapLyapunovIterations"] = get(defaults, "mapLyapunovIterations", get(defaults, "lyapunovIterations", _as_int(get(defaults, "mapIterations", 240), 240)))
        defaults["mapLyapunovTransient"] = get(defaults, "mapLyapunovTransient", get(defaults, "lyapunovTransient", _as_int(get(defaults, "bfTransient", 180), 180)))
        defaults["codim2Periods"] = get(defaults, "codim2Periods", [max(1, first(_as_int_vector(get(defaults, "periods", [1]), [1])))])
        defaults["codim2Kind"] = get(defaults, "codim2Kind", "pd")
        defaults["codim2EndpointMargin"] = get(defaults, "codim2EndpointMargin", 0.0)
        defaults["codim2TrackingMode"] = get(defaults, "codim2TrackingMode", "nearest")
        defaults["codim2AnchorCandidateIndex"] = get(defaults, "codim2AnchorCandidateIndex", 1)
        defaults["codim2DiagnosticsMaxPoints"] = get(defaults, "codim2DiagnosticsMaxPoints", 200)
        defaults["codim2FallbackToStabilityFlips"] = get(defaults, "codim2FallbackToStabilityFlips", true)
        defaults["spectrumParamValues"] = get(defaults, "spectrumParamValues", Float64[])
        defaults["spectrumTimeStart"] = get(defaults, "spectrumTimeStart", 0.0)
        defaults["spectrumTimeStop"] = get(defaults, "spectrumTimeStop", get(defaults, "phaseTimeStop", 20.0))
        defaults["spectrumDt"] = get(defaults, "spectrumDt", 0.01)
        defaults["spectrumTailFraction"] = get(defaults, "spectrumTailFraction", 0.6)
        defaults["spectrumStateIndex"] = get(defaults, "spectrumStateIndex", 1)
        defaults["spectrumWindow"] = get(defaults, "spectrumWindow", "hann")
        defaults["spectrumMaxIters"] = get(defaults, "spectrumMaxIters", 10_000_000)
        spec["analysisDefaults"] = defaults

        presets = Dict{String, Any}[Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(item)) for item in get(spec, "analysisPresets", Any[])]
        if !any(_as_string(get(item, "analysisType", ""), "") == "lyapunov_diagram" for item in presets)
            push!(presets, _default_lyapunov_preset(spec))
        end
        if has_two_params && "lyapunov_field" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "lyapunov_field" for item in presets)
            push!(presets, _default_lyapunov_field_preset(spec))
        end
        if has_two_params && "codim2_curves" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "codim2_curves" for item in presets)
            push!(presets, _default_codim2_preset(spec))
        end
        if "power_spectrum" in supported && !any(_as_string(get(item, "analysisType", ""), "") == "power_spectrum" for item in presets)
            push!(presets, _default_power_spectrum_preset(spec))
        end
        spec["analysisPresets"] = presets
    end
    return specs
end

function _merge_workbench_run_config(base::AbstractDict{<:AbstractString, <:Any},
                                     overrides::AbstractDict{<:AbstractString, <:Any})
    merged = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(base))
    for (k, v) in pairs(overrides)
        merged[String(k)] = deepcopy(v)
    end
    base_params = get(base, "analysisParams", Dict{String, Any}())
    override_params = get(overrides, "analysisParams", Dict{String, Any}())
    if !isempty(base_params) || !isempty(override_params)
        params = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(base_params))
        for (k, v) in pairs(override_params)
            params[String(k)] = deepcopy(v)
        end
        merged["analysisParams"] = params
    end
    return merged
end

function _normalize_workbench_system_spec(spec::AbstractDict{<:AbstractString, <:Any})
    normalized = Dict{String, Any}(String(k) => deepcopy(v) for (k, v) in pairs(spec))
    kind = _as_string(get(normalized, "kind", "discrete"), "discrete")
    schema_defaults = _workbench_schema_default_run_config(kind)
    explicit_defaults = _plain(get(normalized, "analysisDefaults", Dict{String, Any}()))
    normalized["analysisDefaults"] = _merge_workbench_run_config(schema_defaults, explicit_defaults)
    return normalized
end

function _allowed_workbench_run_config_keys(spec::AbstractDict{<:AbstractString, <:Any})
    allowed = Set{String}(["analysisParams", "mapReuseNeighborSeeds"])
    for descriptor in _workbench_analysis_option_schema()
        key = get(descriptor, "key", nothing)
        isnothing(key) || push!(allowed, String(key))
    end
    for key in keys(get(spec, "analysisDefaults", Dict{String, Any}()))
        push!(allowed, String(key))
    end
    return allowed
end

function _sanitize_workbench_run_config(spec::AbstractDict{<:AbstractString, <:Any},
                                        run_config::AbstractDict{<:AbstractString, <:Any})
    allowed = _allowed_workbench_run_config_keys(spec)
    sanitized = Dict{String, Any}()
    for (k, v) in pairs(run_config)
        key = String(k)
        if key == "analysisParams"
            sanitized[key] = _plain(v)
        elseif key in allowed
            sanitized[key] = _plain(v)
        end
    end
    return sanitized
end

